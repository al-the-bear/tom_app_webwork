/// The C4 board projection (D8 §6) — pure, live, and never persisted.
///
/// A board *is* a projection: the body stores conditions, and what the user
/// sees is recomputed from the document on every render. That is why relative
/// `due` windows are safe to write into a column (§5.2) and why a card can
/// legitimately appear in two columns at once (§6.4).
library;

import '../query/index_contract.dart';
import '../categories/category_resolver.dart';
import '../collaboration/annotation_store.dart';
import '../query/property_query.dart';
import '../query/property_sort.dart';
import '../serialize/plain_text_emitter.dart';
import '../serialize/section_projection.dart';
import '../serialize/serialized_block.dart';
import 'board.dart';
import 'document.dart';
import 'ref_resolver.dart';
import 'section.dart';
import 'todo.dart';
import 'todo_index.dart';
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

  /// Where an item card's todo is **stored** — a C3 section body, or a D11
  /// collaboration bucket anchored on the section. Null for a section card and
  /// for a placeholder, which stand for no todo at all.
  ///
  /// Carried rather than re-derived, and that is the point: the two look
  /// identical on the board (§6.2 says an anchored todo is a todo like any
  /// other) and behave differently in exactly two places. The write-through
  /// routes by origin on its own, so a *drop* never needs this — but D8 §3.4
  /// promotion moves an item **out of `content.items`**, which an anchored todo
  /// was never in, and the undo history is the document's, which a store write
  /// does not reach. A surface that guessed the origin from `section.type`
  /// would be right for every anchored todo except the ones anchored on a todo
  /// section, which is the ordinary case.
  final WebworkIndexSource? source;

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
    this.source,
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
  /// owning document, minus the board section itself — see [scopeOf]).
  ///
  /// [documents] resolves the cross-document `$ref`s the tree transcludes. A
  /// transcluded section is part of the rendered tree (D5 §6), so it is part of
  /// the scope; without a resolver the walk stops at the document's edge, which
  /// is the right answer for a pass that has no other documents to read.
  ///
  /// [today] fixes the reference date for relative `due` windows; it defaults
  /// to the viewer's local date, per §5.2.
  ///
  /// [annotations] adds the folder's D11 collaboration todos to the candidate
  /// set. Optional because a board is a pure projection of the document and
  /// must still project without a store — a serialize/print pass has no shell
  /// to get one from — but a board rendered *in the shell* without it silently
  /// omits every anchored todo, which is why the shell always passes one.
  static WebworkBoardProjection build({
    required WebworkDocument document,
    required WebworkSection boardSection,
    WebworkBoard? board,
    DateTime? today,
    WebworkCategoryResolver resolver = const WebworkCategoryResolver(),
    Set<String> documentDefaults = const {},
    WebworkAnnotationStore? annotations,
    WebworkDocumentResolver documents = const WebworkNoExternalDocuments(),
  }) {
    final model = board ?? _boardCodec.boardFromSection(boardSection);
    final now = today ?? DateTime.now();
    final day = DateTime.utc(now.year, now.month, now.day);

    final scope = scopeOf(
      document: document,
      boardSection: boardSection,
      documents: documents,
    );
    // Effective categories per section, resolved inside the document that
    // stores it: a transcluded section's primary path is its own document's
    // (the search index resolves it the same way, D2 §5.1).
    final perDocument = <WebworkDocument, Map<String, Set<String>>>{};
    final effective = <String, Set<String>>{
      for (final section in scope.values)
        section.id: (perDocument[section.document ?? document] ??=
                resolver.effectiveByPrimaryPath(
                  section.document ?? document,
                  documentDefaults: documentDefaults,
                ))[section.id] ??
            const <String>{},
    };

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
            ? _manualCards(scope, column, effective, annotations)
            : _conditionCards(
                scope: scope.values,
                column: column,
                board: model,
                effective: effective,
                pinned: pinned,
                today: day,
                annotations: annotations,
              ),
      ));
    }

    return WebworkBoardProjection(board: model, columns: projected);
  }

  /// The sections a board on [boardSection] projects over (§6.1), keyed by
  /// UUID, in **tree order**: every section reachable from [document]'s root
  /// through its child slots — embedded or not, internal or transcluded from
  /// another document through [documents] — minus the board section itself.
  ///
  /// Reachability is the scope, not membership of the section map: a section
  /// the document stores but no slot reaches (an orphan a merge or a broken
  /// detach left behind) is not part of what the document renders, so a board
  /// does not show it. A transcluded section is part of the rendered tree
  /// (D5 §6), so a board does. Keyed by UUID because §5.4 resolves a pinned
  /// anchor by UUID over exactly this tree, where UUIDs are unique; the first
  /// path that reaches a section wins, which also cuts a `$ref` cycle.
  ///
  /// A reference that does not resolve — a document not loaded, a section
  /// gone — contributes nothing; the walk does not load documents, because a
  /// projection is synchronous by contract (`WebworkDocumentResolver`).
  static Map<String, WebworkSection> scopeOf({
    required WebworkDocument document,
    required WebworkSection boardSection,
    WebworkDocumentResolver documents = const WebworkNoExternalDocuments(),
  }) {
    final scope = <String, WebworkSection>{};
    final root = document.sections[document.rootId];
    if (root == null) return scope;
    // Iterative pre-order walk: a deep tree must not cost a deep Dart stack.
    final stack = <(WebworkDocument, WebworkSection)>[(document, root)];
    while (stack.isNotEmpty) {
      final (holder, section) = stack.removeLast();
      if (scope.containsKey(section.id)) continue;
      scope[section.id] = section;
      final next = <(WebworkDocument, WebworkSection)>[];
      for (final child in section.children) {
        final ref = child.ref;
        final target = ref.isInternal
            ? holder
            : documents.documentFrom(holder, ref.documentLocator!);
        final reached = target?.sections[ref.sectionId];
        if (target != null && reached != null) next.add((target, reached));
      }
      // Pushed in reverse so the first child is visited first.
      stack.addAll(next.reversed);
    }
    scope.remove(boardSection.id);
    return scope;
  }

  static List<WebworkBoardCard> _manualCards(
    Map<String, WebworkSection> scope,
    WebworkBoardColumn column,
    Map<String, Set<String>> effective,
    WebworkAnnotationStore? annotations,
  ) {
    // Manual columns are never sorted — the `order` list *is* the order.
    final cards = <WebworkBoardCard>[];
    for (final anchor in column.order) {
      // Resolved over the board's scope (§5.4 → §6.1), not the section map: a
      // pin on a section the tree no longer reaches is a placeholder, like any
      // other anchor that names nothing the board projects.
      final section = scope[anchor.sectionId];
      if (section == null) {
        cards.add(_placeholder(anchor));
        continue;
      }
      final categories = effective[section.id] ?? const <String>{};
      if (!anchor.isItem) {
        cards.add(_sectionCard(section, categories));
        continue;
      }
      // A pinned item anchor may name a body item *or* an anchored one, and the
      // anchor form is the same either way (§5.4) — so both stores have to be
      // consulted before the anchor is declared unresolvable. Resolving only
      // the body would degrade every anchored todo the user pinned into a
      // placeholder, which reads as "this card is gone".
      //
      // **The body wins a collision**, and the order of these two lines is the
      // whole of that rule. Nothing forbids an annotation whose id equals a
      // body item's on the same section — the two ids are minted by different
      // subsystems — and an anchor cannot distinguish them, because §5.4 gives
      // it no place to say which store it meant. Body-first is the answer that
      // keeps a pin resolving to the thing the section itself contains.
      final body = _bodyItem(section, anchor.itemId!);
      final item =
          body ?? _anchoredItem(annotations, section.id, anchor.itemId!);
      if (item == null) {
        cards.add(_placeholder(anchor));
        continue;
      }
      cards.add(_itemCard(
        section,
        item,
        categories,
        body == null
            ? WebworkIndexSource.collaboration
            : WebworkIndexSource.section,
      ));
    }
    return cards;
  }

  /// The body item [itemId] names, or null when the section has no body items.
  static WebworkTodo? _bodyItem(WebworkSection section, String itemId) =>
      section.type == WebworkSectionType.todo
          ? _todoCodec.listFromSection(section).byId(itemId)
          : null;

  /// The D11 collaboration todo [itemId] names on [sectionId], if the store
  /// holds one. Reads the loaded state only — the projection is synchronous by
  /// contract, so a bucket the store has not fetched yet simply is not there
  /// and reappears on the rebuild the store's change event triggers.
  static WebworkTodo? _anchoredItem(
    WebworkAnnotationStore? annotations,
    String sectionId,
    String itemId,
  ) {
    if (annotations == null) return null;
    for (final annotated in annotations.annotationsFor(sectionId).todos) {
      if (annotated.id == itemId) return annotated.todo;
    }
    return null;
  }

  static List<WebworkBoardCard> _conditionCards({
    required Iterable<WebworkSection> scope,
    required WebworkBoardColumn column,
    required WebworkBoard board,
    required Map<String, Set<String>> effective,
    required Set<WebworkCardAnchor> pinned,
    required DateTime today,
    required WebworkAnnotationStore? annotations,
  }) {
    final condition = column.match!;
    // An empty `match: {}` selects **nothing** on a board (§5.2): a column
    // shows what its condition names, and one that names nothing — a column
    // just created, or just converted from manual — is empty until a facet is
    // chosen. The evaluator's own reading of an empty query ("no constraint")
    // is right for a filter, where no control set means no filtering, and
    // wrong for a column, where it would put every section of the document in
    // a column the user has not configured yet.
    if (condition.isEmpty) return const [];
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

      // §6.2's "a non-todo section has no items" is a statement about *body*
      // items: a text section's content genuinely holds none. A D11 todo is
      // anchored on the section from outside and hangs off any type at all, so
      // applying the body rule to it would hide every collaboration todo on
      // every section that is not itself a todo list — which is most of them.
      for (final candidate in [
        if (section.type == WebworkSectionType.todo)
          for (final item in _todoCodec.listFromSection(section).items)
            (item: item, source: WebworkIndexSource.section),
        if (annotations != null)
          for (final annotated in annotations.annotationsFor(section.id).todos)
            (item: annotated.todo, source: WebworkIndexSource.collaboration),
      ]) {
        final item = candidate.item;
        if (!query.matches(itemLookup(section, item, categories))) continue;
        final card = _itemCard(section, item, categories, candidate.source);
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
            WebworkMatchCondition.keyType => section.typeName,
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
            WebworkMatchCondition.keyType => section.typeName,
            WebworkMatchCondition.keyCategory => categories,
            _ => webworkTodoProperty(item, key),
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
    WebworkIndexSource source,
  ) =>
      WebworkBoardCard(
        kind: WebworkCardKind.item,
        sectionId: section.id,
        itemId: item.id,
        section: section,
        item: item,
        source: source,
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
List<WebworkSerializedBlock> webworkProjectBoardBody(
        WebworkProjectionContext context) =>
    WebworkBoardProjection.build(
      document: context.document,
      boardSection: context.section,
      today: context.today,
      documents: context.resolver,
    ).project();
