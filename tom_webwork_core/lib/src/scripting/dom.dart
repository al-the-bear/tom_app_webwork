import 'package:tom_core_query/tom_core_query.dart';

import 'package:meta/meta.dart';
import 'package:uuid/uuid.dart';

import '../categories/category_resolver.dart';
import '../model/board.dart';
import '../model/board_projection.dart';
import '../model/document.dart';
import '../model/password_exclusion.dart';
import '../model/ref.dart';
import '../model/ref_resolver.dart';
import '../model/section.dart';
import '../ops/instantiate.dart';
import '../model/tree_path.dart';
import '../ops/sheet_structure.dart';
import '../storage/document_format.dart';
import '../storage/document_store.dart' show WebworkSaveResult;
import 'content_views.dart';
import 'dom_command.dart';

/// Where a DOM write goes (D32 §3.1).
///
/// Two implementations exist because a run happens in a worker isolate: the
/// owner applies straight onto the real document, the worker applies onto its
/// replica *and* forwards. Both route through [webworkApplyDomCommand], so
/// there is exactly one place a script write becomes a §2.3 mutation.
abstract interface class WebworkDomSink {
  /// Applies one write. Throws [WebworkDomBudgetException] once the run has
  /// spent its mutation budget.
  void apply(WebworkDomCommand command);

  /// How many writes have been applied — the §6.2 mutation budget's meter and
  /// the `mutationCount` a [ScriptRunRecord] reports.
  int get mutationCount;
}

/// Raised when a run exceeds its §6.2 mutation budget.
///
/// It is a throw rather than a silent stop because a partially-applied run must
/// roll back, and the only thing that triggers a rollback is an exception
/// escaping the group body.
class WebworkDomBudgetException implements Exception {
  final int budget;

  const WebworkDomBudgetException(this.budget);

  @override
  String toString() =>
      'WebworkDomBudgetException: the run exceeded its budget of $budget '
      'document mutations.';
}

/// Raised when a script asks the DOM for something the document does not have.
class WebworkDomException implements Exception {
  final String message;

  const WebworkDomException(this.message);

  @override
  String toString() => 'WebworkDomException: $message';
}

/// The owner-side sink: applies each command to [document] through §2.3.
class WebworkLocalDomSink implements WebworkDomSink {
  final WebworkDocument document;
  final int budget;

  /// Where [document] is loaded, when known — what a cross-backend child slot
  /// is refused against (D3 §2.2, [webworkApplyDomCommand]).
  final String? documentLocator;

  WebworkLocalDomSink(this.document,
      {this.budget = 100000, this.documentLocator});

  @override
  int get mutationCount => _count;
  int _count = 0;

  /// Whether a [WebworkDomCommandKind.save] reached this sink (D32 §2.2).
  ///
  /// Recorded, never performed here: a save inside a run would write a state
  /// the run might still roll back, so the run's **owner** performs it once
  /// the run has kept its writes, and a run that fails never saves.
  bool get saveRequested => _saveRequested;
  bool _saveRequested = false;

  /// The D7 §6 row/column operations applied, in order.
  ///
  /// A run's world is one document, so what a shift moves outside it — sheets
  /// in other open documents, the folder's annotation anchors — is left for
  /// the owner of those stores, which reads this.
  List<WebworkSheetShiftRecord> get sheetShifts =>
      List.unmodifiable(_sheetShifts);
  final List<WebworkSheetShiftRecord> _sheetShifts = [];

  @override
  void apply(WebworkDomCommand command) {
    if (!command.kind.isMutation) {
      _saveRequested = true;
      return;
    }
    if (_count >= budget) throw WebworkDomBudgetException(budget);
    webworkApplyDomCommand(document, command,
        documentLocator: documentLocator);
    // Counted once it has applied, as the replica sink counts: a refused
    // command is not a mutation, and the meter is what names a failed step.
    _count++;
    if (command.kind == WebworkDomCommandKind.restructureSheet) {
      _sheetShifts.add(WebworkSheetShiftRecord(
        command.args['id']! as String,
        WebworkSheetShift.fromMap(
          Map<String, Object?>.from(command.args['shift']! as Map),
        ),
      ));
    }
  }
}

/// The worker-side sink: applies to the replica so the script reads back its
/// own writes, and hands the command to [_onCommand] for the owner to apply.
///
/// The forward is deliberately fire-and-forget. There is no synchronous
/// cross-isolate call in Dart and `D4rt.execute` is synchronous, so a blocking
/// round trip per write cannot exist. Ordering is what actually matters, and a
/// `SendPort` preserves it — so the owner replays the writes in the order the
/// script made them, which is what D2 §8.2 promises about the change stream.
class WebworkReplicaDomSink implements WebworkDomSink {
  final WebworkDocument replica;
  final void Function(WebworkDomCommand command) _onCommand;
  final int budget;

  /// Where the document the replica copies is loaded, when known — see
  /// [WebworkLocalDomSink.documentLocator].
  final String? documentLocator;

  WebworkReplicaDomSink(
    this.replica,
    this._onCommand, {
    this.budget = 100000,
    this.documentLocator,
  });

  @override
  int get mutationCount => _count;
  int _count = 0;

  @override
  void apply(WebworkDomCommand command) {
    if (!command.kind.isMutation) {
      // A save changes nothing the replica holds; it is the owner's to
      // perform, so it only travels.
      _onCommand(command);
      return;
    }
    if (_count >= budget) throw WebworkDomBudgetException(budget);
    // Apply first: a command the replica rejects (a missing parent, an id that
    // is already taken) must not reach the owner, or the two would diverge and
    // the owner's rollback would be undoing a write the script never made.
    webworkApplyDomCommand(replica, command,
        documentLocator: documentLocator);
    _count++;
    _onCommand(command);
  }
}

/// Saves the document open under a locator through its owner's lifecycle
/// (D32 §2.2) — the D3 storage path the shell's own Save takes.
typedef WebworkDomSave = Future<WebworkSaveResult?> Function(String locator);

/// Loads a document that is not open, through the owner's document cache
/// (D32 §2.1 `openIfNeeded`), or answers null when it cannot be loaded.
///
/// Synchronous because the DOM is: a script's `document(locator)` cannot
/// await, so an opener answers from what the host already holds (the D3
/// document cache, the referenced-documents set) rather than starting I/O.
typedef WebworkDomOpen = WebworkDocument? Function(String locator);

/// What a DOM's **owner** lends it beyond the one document it was built over
/// (D32 §2.1, §2.2): where that document is open, which others are, how to
/// reach or load one, and how to save.
///
/// Every member is a host decision, so every member defaults to "this owner
/// lends nothing" — a DOM built with no context reaches its own document, lists
/// nothing else, opens nothing and cannot save. A refusal is then the honest
/// answer, not a missing feature: the D35 proxy and an agent run are built
/// that way on purpose.
///
/// Inside a script run the owner is on the other side of an isolate boundary
/// and every call into the DOM is synchronous, so the worker's context holds
/// no [documentAt] or [open] at all: a run reaches its own document and
/// nothing else (D32 §2.1, as built). Its [save] is a command the owner
/// performs after the run.
class WebworkDomContext {
  const WebworkDomContext({
    this.locator,
    this.openDocuments = const [],
    this.documentAt,
    this.open,
    this.save,
    this.allowSave = false,
  });

  /// Where the DOM's own document is open, or null when the owner has no
  /// locator to give.
  final String? locator;

  /// The locators of every other open document (D2 §8.1 `open·*`), as the
  /// owner listed them when the DOM was built.
  final List<String> openDocuments;

  /// An open document by locator — the owner's workspace. Null when the owner
  /// lends no other document.
  final WebworkDocument? Function(String locator)? documentAt;

  /// The `openIfNeeded` path. Null when the owner binds no opener, and then a
  /// request to open is **refused** rather than answered with null: null means
  /// "does not resolve", which nobody has checked.
  final WebworkDomOpen? open;

  /// The owner's save. Null when nothing is bound, and then `save()` refuses.
  final WebworkDomSave? save;

  /// The resolved D32 §4.3.1 `allowSave` of the run the DOM serves. False
  /// unless an owner says otherwise: a DOM nobody resolved permissions for is
  /// not one that may write storage.
  final bool allowSave;

  /// This context for a document open under [locator] — the same lending,
  /// rooted at another document.
  WebworkDomContext at(String locator) => WebworkDomContext(
        locator: locator,
        openDocuments: openDocuments,
        documentAt: documentAt,
        open: open,
        save: save,
        allowSave: allowSave,
      );
}

/// The document object model a script sees (D32 §2).
///
/// A façade, never a second model: it reads the live [WebworkDocument] and
/// writes by emitting [WebworkDomCommand]s onto a [WebworkDomSink] (seam S27).
/// It holds no state of its own beyond those references, so a handle can
/// never go stale in a way the document has not.
class WebworkDom {
  /// §2.1 `currentDocument` — the document the DOM (and a run) is bound to.
  final WebworkDocumentHandle currentDocument;

  /// What the owner lends beyond [currentDocument].
  final WebworkDomContext context;

  final WebworkDomScope? _scope;

  WebworkDom(
    WebworkDocument document,
    WebworkDomSink sink, {
    this.context = const WebworkDomContext(),
  })  : _scope = null,
        currentDocument =
            WebworkDocumentHandle(document, sink, context: context);

  WebworkDom._scoped(
    WebworkDocument document,
    WebworkDomSink sink,
    this.context,
  )   : _scope = const WebworkDomScope(),
        currentDocument = WebworkDocumentHandle(
          document,
          WebworkScopedDomSink(document, sink),
          scope: const WebworkDomScope(),
          context: context,
        );

  /// The sink's meter, which is what a run record reports.
  int get mutationCount => currentDocument._sink.mutationCount;

  /// The run's resolver: what a reference held by [currentDocument] resolves
  /// through, *read-only* — the DOM's own document under
  /// [WebworkDomContext.locator], and beside it whatever the owner lends by
  /// [WebworkDomContext.documentAt]. It never opens anything.
  ///
  /// This is what `formula.sheet(ref)` reads through (D34 §5.4), so a sheet
  /// reference resolves as the grid resolves it: from the holding document,
  /// relative to its locator. Inside a worker the owner lends no other
  /// document, so the resolver places the run's replica and nothing else; a
  /// reference into another open document then reads as not loaded — the
  /// same refusal `document(locator)` makes, as a value rather than a throw,
  /// because a formula is not allowed to abort.
  WebworkDocumentResolver get resolver => _DomDocuments(this);

  /// §2.1 — the locators of every open document, [currentDocument]'s first
  /// when the owner gave it one.
  List<String> get documents => [
        if (context.locator != null) context.locator!,
        for (final locator in context.openDocuments)
          if (locator != context.locator) locator,
      ];

  /// §2.1 — the document open under [locator], or null when [locator] does not
  /// resolve.
  ///
  /// [currentDocument] answers for its own locator. Another open document is
  /// reached through the owner's [WebworkDomContext.documentAt]; one the owner
  /// lists as open and lends no route to — every other document, inside a
  /// script run — is a [WebworkDomException], because null would say it does
  /// not exist. With [openIfNeeded], a document that is not open is loaded
  /// through the owner's [WebworkDomContext.open]; with no opener bound that
  /// is refused, for the same reason.
  WebworkDocumentHandle? document(String locator,
      {bool openIfNeeded = false}) {
    if (locator == context.locator) return currentDocument;
    final open = context.documentAt?.call(locator);
    if (open != null) return _handleOver(open, locator);
    if (context.openDocuments.contains(locator)) {
      throw WebworkDomException(
        '"$locator" is open, but this DOM cannot reach it: a script run '
        'reaches its own document only.',
      );
    }
    if (!openIfNeeded) return null;
    final opener = context.open;
    if (opener == null) {
      throw WebworkDomException(
        'No document opener is bound to this DOM, so "$locator" cannot be '
        'opened.',
      );
    }
    final loaded = opener(locator);
    return loaded == null ? null : _handleOver(loaded, locator);
  }

  WebworkDocumentHandle _handleOver(WebworkDocument document, String locator) {
    final sink = WebworkLocalDomSink(document, documentLocator: locator);
    final scope = _scope;
    return WebworkDocumentHandle(
      document,
      scope == null ? sink : WebworkScopedDomSink(document, sink, scope),
      scope: scope,
      context: context.at(locator),
    );
  }

  /// §2.1 — a reference string in the format §4.1 form, parsed by the one
  /// parser ([WebworkRef.parse]). A script never assembles one by
  /// concatenation (S2).
  WebworkRef parseRef(String encoded) => WebworkRef.parse(encoded);
}

/// The D35 §4 scope-bound proxy (seam S31): the **only** handle that may be
/// injected into an agent tool call or an agent-initiated script run.
///
/// A section whose content is withheld (the S9 predicate — a password
/// section) is **structurally absent** from it: not enumerated, not
/// addressable, never returned by `find`, present in a parent's `children`
/// only as a contentless [WebworkChildSlot.isOpaque] slot that keeps its
/// index, and not writable. Its writes pass through a [WebworkScopedDomSink],
/// which also refuses any write whose transitive effect reaches an absent
/// section — and a save, which an agent never performs (D32 §2.2).
///
/// A type of its own, so a consumer that must only ever hold the proxy —
/// `WebworkAgentDocument` — can say so in its signature rather than trusting
/// every caller.
final class WebworkScopedDom extends WebworkDom {
  WebworkScopedDom(
    WebworkDocument document,
    WebworkDomSink sink, {
    WebworkDomContext context = const WebworkDomContext(),
  }) : super._scoped(document, sink, context);
}

/// Which sections a scoped handle leaves out (D35 §4.1).
///
/// It asks the one S9 predicate and holds no type test of its own (§4.5).
class WebworkDomScope {
  const WebworkDomScope();

  /// Whether [section] is absent from the handle. The root never is — a
  /// document's root is the handle's own starting point, and the format never
  /// lets a password section be one.
  bool hides(WebworkSection section) =>
      section.id != section.document?.rootId &&
      webworkWithholdsPasswordContent(section);

  /// Whether every section reachable from [section] through internal child
  /// slots — [section] itself included — is present in the handle.
  bool subtreeVisible(WebworkSection section) {
    final document = section.document;
    final seen = <String>{};
    bool walk(WebworkSection s) {
      if (!seen.add(s.id)) return true;
      if (hides(s)) return false;
      for (final child in s.children) {
        if (!child.ref.isInternal) continue;
        final target = document?.sections[child.ref.sectionId];
        if (target != null && !walk(target)) return false;
      }
      return true;
    }

    return walk(section);
  }
}

/// D32 §2.2's `metadata` — read-only facts about a document a script may read
/// and never change (format version, root id and container form are D1's).
class WebworkDocumentMetadata {
  const WebworkDocumentMetadata({
    required this.formatVersion,
    required this.rootId,
    required this.containerForm,
    required this.dirty,
    this.migratedFrom,
  });

  final String formatVersion;
  final String rootId;

  /// The container form the document is open in, from its locator; null when
  /// the owner gave no locator, or one with no Webwork extension.
  final WebworkDocumentFormat? containerForm;

  /// D2 §8.1 — whether the in-memory document differs from what is stored.
  final bool dirty;

  /// The older major the document was migrated from on load, or null.
  final String? migratedFrom;

  /// D2 §8.1's state. A DOM only ever holds an open document, so it is one of
  /// the two `open·*` states.
  String get lifecycleState => dirty ? 'open·dirty' : 'open·clean';
}

/// The tree-order walk every primary path comes from: depth-first, pre-order,
/// internal children only, first path reached wins (D2 §5.1's choice — the
/// one `WebworkCategoryResolver.effectiveByPrimaryPath` makes too). Sections
/// the root does not reach start a path of their own, after the reachable
/// ones and by id ascending, so the order is total.
Map<String, WebworkTreePath> _primaryPaths(WebworkDocument document) {
  final paths = <String, WebworkTreePath>{};
  void walk(WebworkSection section, WebworkTreePath path) {
    if (paths.containsKey(section.id)) return;
    paths[section.id] = path;
    final children = section.children;
    for (var i = 0; i < children.length; i++) {
      final ref = children[i].ref;
      if (!ref.isInternal) continue;
      final child = document.sections[ref.sectionId];
      if (child != null) walk(child, path.child(section.id, i));
    }
  }

  final root = document.sections[document.rootId];
  if (root != null) walk(root, WebworkTreePath.start(root.id));
  final orphans = document.sections.keys
      .where((id) => !paths.containsKey(id))
      .toList()
    ..sort();
  for (final id in orphans) {
    paths[id] = WebworkTreePath.start(id);
  }
  return paths;
}

/// [WebworkDom.resolver]: the DOM's own document and what its context lends.
final class _DomDocuments implements WebworkDocumentResolver {
  final WebworkDom dom;

  const _DomDocuments(this.dom);

  @override
  WebworkDocument? documentAt(String locator) {
    if (locator == dom.context.locator) return dom.currentDocument._document;
    return dom.context.documentAt?.call(locator);
  }

  @override
  String? locatorOf(WebworkDocument document) {
    if (identical(document, dom.currentDocument._document)) {
      return dom.context.locator;
    }
    final lent = dom.context.documentAt;
    if (lent == null) return null;
    for (final locator in dom.context.openDocuments) {
      if (identical(lent(locator), document)) return locator;
    }
    return null;
  }
}

/// §2.2 — the document handle.
class WebworkDocumentHandle {
  final WebworkDocument _document;
  final WebworkDomSink _sink;
  final WebworkDomScope? _scope;
  final WebworkDomContext _context;

  WebworkDocumentHandle(
    this._document,
    this._sink, {
    WebworkDomScope? scope,
    WebworkDomContext context = const WebworkDomContext(),
  })  : _scope = scope,
        _context = context;

  /// Where this document is open, or null when its owner gave no locator.
  String? get locator => _context.locator;

  /// D2 §2.1's monotonic document version.
  int get version => _document.version;

  /// D32 §2.2's read-only metadata.
  WebworkDocumentMetadata get metadata {
    final locator = _context.locator;
    WebworkDocumentFormat? form;
    if (locator != null) {
      try {
        form = WebworkDocumentFormat.fromLocator(locator);
      } on FormatException {
        form = null;
      }
    }
    return WebworkDocumentMetadata(
      formatVersion: _document.formatVersion,
      rootId: _document.rootId,
      containerForm: form,
      dirty: _document.dirty,
      migratedFrom: _document.migratedFrom,
    );
  }

  String get rootId => _document.rootId;

  WebworkSectionHandle get root => WebworkSectionHandle._(
      _document, _document.rootId, _sink, _scope,
      WebworkTreePath.start(_document.rootId));

  bool _present(WebworkSection section) => !(_scope?.hides(section) ?? false);

  /// Every section in the document, in tree order (D8 §5.3's source order).
  List<WebworkSectionHandle> get sections => [
        for (final entry in _primaryPaths(_document).entries)
          if (_present(_document.sections[entry.key]!))
            WebworkSectionHandle._(
                _document, entry.key, _sink, _scope, entry.value),
      ];

  /// The section with [id] on its **primary path**, or null. Null rather than a
  /// throw because "is there a section with this id" is a question a script
  /// legitimately asks.
  ///
  /// Under a scope, a section the scope hides answers exactly as an id that
  /// was never allocated does (D35 §4.3): a distinguishable denial would be an
  /// existence oracle.
  WebworkSectionHandle? section(String id) {
    final section = _document.sections[id];
    if (section == null || !_present(section)) return null;
    return WebworkSectionHandle._(
        _document, id, _sink, _scope, _primaryPaths(_document)[id]!);
  }

  /// The section with [id] or a [WebworkDomException] — the form to use when
  /// absence is a bug in the script rather than an answer.
  WebworkSectionHandle require(String id) =>
      section(id) ??
      (throw WebworkDomException('No section with id "$id" in this document.'));

  /// §2.2 `find`, over the **D8 §5.2 `match:` grammar** rather than a second
  /// query language, in the **D8 §5.3** deterministic order.
  ///
  /// [match] is the same map a board column's `match:` block holds, so a script
  /// that filters sections and a board that groups them are saying the same
  /// thing in the same words. Item facets (`status`, `priority`, `due`) name
  /// todo items, not sections, and read as unset here — a query that uses only
  /// those matches nothing, which is the honest answer.
  ///
  /// `category:` reads a section's **effective** categories (D2 §3.3), as a
  /// board column does — the stored list is only what the section adds to what
  /// it inherits, and a script that asked it would disagree with the board
  /// about the same `match:` block. A script is headless, so the root context
  /// is empty rather than any workspace's configured defaults.
  ///
  /// [sort] is a list of D8 §5.3 keys (`headline`, `due`, `priority`,
  /// `created`, `modified`), applied in order, with §5.3's rules: unset sorts
  /// last whatever the direction, and ties break by UUID ascending. `due` and
  /// `priority` are item facets and read as unset on a section, so they order
  /// nothing — exactly as they do for a board's section cards. Absent or empty
  /// is §5.3's source order: tree order.
  List<WebworkSectionHandle> find(
    Map<String, Object?> match, {
    List<String>? sort,
    DateTime? today,
  }) {
    final keys = [
      for (final key in sort ?? const <String>[])
        WebworkBoardSortKey.parse(key),
    ];
    final condition = WebworkMatchCondition.fromMap(match);
    final query = condition.lower(today: today ?? DateTime.now().toUtc());
    final effective =
        const WebworkCategoryResolver().effectiveByPrimaryPath(_document);
    final paths = _primaryPaths(_document);
    final hits = [
      for (final entry in paths.entries)
        if (_present(_document.sections[entry.key]!) &&
            query.matches(WebworkBoardProjection.sectionLookup(
                _document.sections[entry.key]!,
                effective[entry.key] ?? const <String>{})))
          _document.sections[entry.key]!,
    ];
    if (keys.isNotEmpty) hits.sort(_sectionOrder(keys));
    return [
      for (final section in hits)
        WebworkSectionHandle._(
            _document, section.id, _sink, _scope, paths[section.id]!),
    ];
  }

  /// D8 §5.3 over sections: each key in turn, unset last, then UUID ascending.
  static int Function(WebworkSection, WebworkSection) _sectionOrder(
    List<WebworkBoardSortKey> keys,
  ) {
    final sorters = [
      for (final key in keys)
        TomPropertySorter<WebworkSection>(
          value: (section) => switch (key) {
            WebworkBoardSortKey.headline => section.headline,
            // Item facets: a section carries neither (§2.2).
            WebworkBoardSortKey.due || WebworkBoardSortKey.priority => null,
            WebworkBoardSortKey.created => section.created,
            WebworkBoardSortKey.modified => section.modified,
          },
          // Equal on this key means "ask the next one"; the UUID is last.
          tieBreak: (_) => const [],
          descending: key.descending,
          caseInsensitive: key == WebworkBoardSortKey.headline,
        ),
    ];
    return (a, b) {
      for (final sorter in sorters) {
        final result = sorter.compare(a, b);
        if (result != 0) return result;
      }
      return a.id.compareTo(b.id);
    };
  }

  /// §2.3 `createSection`, optionally slotting the new section under [parentId].
  WebworkSectionHandle createSection({
    required String id,
    required WebworkSectionType type,
    String headline = '',
    List<String>? categories,
    Map<String, Object?>? content,
    String? parentId,
    int? index,
    bool embedded = false,
    String? alias,
  }) {
    // D10, woneqrc3/woneqrc14 amendments: wave 1 ships the password type
    // read-only, so no script creates one — in any document, under any
    // profile. Refused here, before a command exists, so neither the worker's
    // replica nor the owner's document ever holds it. Core's own
    // `WebworkDocument.createSection` is unchanged: stores, the merge and the
    // later editing flow (wtwoprp32) create through it.
    if (webworkTypeWithholdsContent(type)) {
      throw WebworkDomException(
        'A ${type.name} section cannot be created from a script: password '
        'entries are read-only in this version. Create the entry in TomPass '
        'or another KeePass-family app.',
      );
    }
    _sink.apply(WebworkDomCommand(WebworkDomCommandKind.createSection, {
      'id': id,
      'type': type.name,
      'headline': headline,
      'categories': categories,
      'content': content,
      'parentId': parentId,
      'index': index,
      'embedded': embedded,
      'alias': alias,
    }));
    return require(id);
  }

  /// §2.2 `deleteSection` — D2 §2.3's operation verbatim: the section and
  /// every internal child slot that names it. A handle to it then throws on
  /// any access (§2.3).
  void deleteSection(String id) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.deleteSection, {'id': id}),
      );

  /// §2.2 `save()` — the owner's D3 save path, the shell's own.
  ///
  /// Refused with a [WebworkDomException] unless the resolved permissions say
  /// `allowSave` (§4.3.1 — a `full` run may, an `agent` run may not) **and**
  /// the owner bound a save. Inside a script run the save is a command the
  /// owner performs once the run has kept its writes, so the future completes
  /// with null there: the outcome does not exist until the run has ended, and
  /// it is on the run's result. A run that fails never saves.
  Future<WebworkSaveResult?> save() {
    if (!_context.allowSave) {
      throw const WebworkDomException(
        'Saving is not permitted under this run\'s permissions (allowSave).',
      );
    }
    final save = _context.save;
    if (save == null) {
      throw const WebworkDomException(
        'No save is bound to this document, so it cannot be saved from here.',
      );
    }
    return save(_context.locator ?? '');
  }

  /// D27 §3 `instantiateTemplate`: a deep copy of [templateId]'s subtree under
  /// fresh ids, slotted under [parentId] at [index] (appended when null).
  /// Returns the new root. Within this document only — a run is scoped to one.
  WebworkSectionHandle instantiateTemplate(
    String templateId, {
    required String parentId,
    int? index,
    bool clearTemplateFlag = true,
  }) {
    final count = webworkTemplateSubtree(_document, templateId).length;
    if (count == 0) {
      throw WebworkDomException('No section with id "$templateId" in this '
          'document.');
    }
    const uuid = Uuid();
    final ids = [for (var i = 0; i < count; i++) uuid.v4()];
    _sink.apply(WebworkDomCommand(WebworkDomCommandKind.instantiateTemplate, {
      'templateId': templateId,
      'parentId': parentId,
      'index': index,
      'clearTemplateFlag': clearTemplateFlag,
      'ids': ids,
      'now': DateTime.now().toUtc().toIso8601String(),
    }));
    return require(ids.first);
  }
}

/// §2.3 — one section, as reached by one path.
///
/// **An address, not a reference to an object.** A handle holds the
/// document, the section's id and the path it was reached by, and resolves the
/// section on every access — so it is live, it never caches content, and once
/// the section is deleted every accessor, read or write, throws [StateError]
/// (§2.3). An undo that restores the section makes the handle good again,
/// because the address is good again.
///
/// Every setter is a command; nothing here touches a section field. That is not
/// a stylistic preference: `WebworkSection`'s field-writing hand is `@internal`
/// and `tool/package_seams.dart` rule S8 fails the build for any file inside
/// core that reaches it outside the mutation API.
class WebworkSectionHandle {
  final WebworkDocument _document;
  final String id;
  final WebworkDomSink _sink;
  final WebworkDomScope? _scope;

  /// §2.3 `path` — the `(parent, index)` chain this handle was reached by.
  final WebworkTreePath path;

  WebworkSectionHandle._(
    this._document,
    this.id,
    this._sink,
    this._scope,
    this.path,
  );

  WebworkSection get _section =>
      _document.sections[id] ??
      (throw StateError(
        'Section $id has been deleted; this handle no longer refers to '
        'anything.',
      ));

  /// Throws [StateError] when the section is gone — what every accessor that
  /// does not otherwise read the section calls first.
  void _ensureLive() => _section;

  bool get _withheld => webworkWithholdsPasswordContent(_section);

  String get headline => _section.headline;
  WebworkSectionType get type => _section.type;

  /// §2.3 — the **verbatim** stored list (D2 §3.1).
  List<String> get categories => _section.categories;

  /// The body — **empty for a password section** on every DOM, scoped or not
  /// (D32 §2.4 / §5, the one S9 predicate). The surface returns no protected
  /// value under any profile; the typed view says which fields exist.
  Map<String, Object?> get content =>
      _withheld ? const <String, Object?>{} : _section.content;

  bool get template => _section.template;
  DateTime get created => _section.created;
  DateTime get modified => _section.modified;

  /// §2.3 `effectiveCategories` — resolved for **this handle's** [path]
  /// (D2 §3.3), by `WebworkCategoryResolver`, never re-derived. A handle
  /// reached by another path may answer differently; that is what the path
  /// is for. The root context is empty, as `find`'s is.
  ///
  /// A path an edit has since made stale — a slot moved or removed — is an
  /// [ArgumentError] from the resolver: the handle's ancestry no longer
  /// exists, and guessing another would answer a different question.
  Set<String> get effectiveCategories {
    _ensureLive();
    return const WebworkCategoryResolver().effectiveForPath(_document, path);
  }

  /// §2.3 `parent` — the section this handle was reached through, on the path
  /// above it; null at the path's start, and null when a scope leaves the
  /// parent out.
  WebworkSectionHandle? get parent {
    _ensureLive();
    if (path.hops.isEmpty) return null;
    final hop = path.hops.last;
    final parent = _document.sections[hop.parentId];
    if (parent == null || (_scope?.hides(parent) ?? false)) return null;
    var above = WebworkTreePath.start(path.startId);
    for (final h in path.hops.take(path.hops.length - 1)) {
      above = above.child(h.parentId, h.index);
    }
    return WebworkSectionHandle._(
        _document, hop.parentId, _sink, _scope, above);
  }

  WebworkChildList get children => WebworkChildList._(this);

  /// The model object behind this handle, **as the DOM may show it**: for a
  /// password section an unowned copy with the body withheld (D32 §2.4 / §5),
  /// on every DOM, scoped or not.
  ///
  /// Exposed for the §2.4 content views, which project a *typed* reading of the
  /// same body and need the section to hand to a codec or to the one S9
  /// plain-text visitor. It is a read door and not a write one: `WebworkSection`
  /// carries no public setters, and seam S8 fails the build for any file in core
  /// that reaches its `@internal` write hand outside the mutation API.
  WebworkSection get rawSection {
    final section = _section;
    if (!webworkWithholdsPasswordContent(section)) return section;
    return WebworkSection(
      id: section.id,
      headline: section.headline,
      type: section.type,
      categories: section.categories,
      children: section.children,
      created: section.created,
      modified: section.modified,
      template: section.template,
    );
  }

  /// The live model object, body included — for the one reader in core that
  /// reports a password section's **field names** and never a value
  /// ([WebworkPasswordContentView.fieldNames]).
  @internal
  WebworkSection get modelSection => _section;

  /// The D32 §2.4 typed view of this section's body.
  WebworkContentView get view => webworkContentViewFor(this);

  /// §2.3 `contentAs<T>()` — [view] as [T], or an [ArgumentError] when this
  /// section's type has another view.
  T contentAs<T extends WebworkContentView>() {
    final view = this.view;
    if (view is T) return view;
    throw ArgumentError(
      'Section $id is a ${type.name} section; its view is '
      '${view.runtimeType}, not $T.',
    );
  }

  set headline(String value) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateHeadline, {
          'id': _section.id,
          'headline': value,
        }),
      );

  /// Applies a D7 §6 row/column operation to this spreadsheet — the whole
  /// rewrite, as one command. Reached through the `spreadsheet` view's four
  /// members; on any other section type the replay refuses and the run fails.
  void applySheetShift(WebworkSheetShift shift) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.restructureSheet, {
          'id': _section.id,
          'shift': shift.toMap(),
        }),
      );

  /// Replaces the whole body. Whole-body rather than per-key because §2.3's
  /// `updateContent` is whole-body, and a per-key setter would have to read,
  /// merge and write — three steps whose inverse is the same one write, but
  /// which a concurrent merge could interleave.
  void setContent(Map<String, Object?> content) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateContent, {
          'id': _section.id,
          'content': content,
        }),
      );

  /// §2.3 `categories =` — stores the list **verbatim**. A name D2 §3.2
  /// forbids is refused (§7.4), and the run fails.
  void setCategories(List<String> categories) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateCategories, {
          'id': _section.id,
          'categories': categories,
        }),
      );

  set type(WebworkSectionType value) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateType, {
          'id': _section.id,
          'type': value.name,
        }),
      );

  set template(bool value) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.updateTemplate, {
          'id': _section.id,
          'template': value,
        }),
      );

  void delete() => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.deleteSection,
            {'id': _section.id}),
      );

  @override
  String toString() => 'WebworkSectionHandle($id)';
}

/// §2.3 — a section's child slots, as a list-ish surface.
class WebworkChildList {
  final WebworkSectionHandle _owner;

  WebworkChildList._(this._owner);

  WebworkSection get _section => _owner._section;
  WebworkDomSink get _sink => _owner._sink;

  int get length => _section.children.length;
  bool get isEmpty => length == 0;
  bool get isNotEmpty => length > 0;

  WebworkChildSlot operator [](int index) {
    if (index < 0 || index >= length) {
      throw WebworkDomException(
        'Child index $index is out of range for section ${_section.id} '
        '(length $length).',
      );
    }
    return WebworkChildSlot._(_owner, index);
  }

  List<WebworkChildSlot> toList() =>
      [for (var i = 0; i < length; i++) this[i]];

  /// Inserts an existing section as a child at [index] (append when null).
  void insert(
    String sectionId, {
    int? index,
    String? documentLocator,
    bool embedded = false,
    String? alias,
  }) =>
      _sink.apply(WebworkDomCommand(WebworkDomCommandKind.insertChild, {
        'parentId': _section.id,
        'index': index,
        'sectionId': sectionId,
        'documentLocator': documentLocator,
        'embedded': embedded,
        'alias': alias,
      }));

  void removeAt(int index) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.removeChild, {
          'parentId': _section.id,
          'index': index,
        }),
      );

  /// Moves a slot within this section, or into [toParentId] when given.
  void move(int fromIndex, int toIndex, {String? toParentId}) => _sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.moveChild, {
          'fromParentId': _section.id,
          'fromIndex': fromIndex,
          'toParentId': toParentId ?? _section.id,
          'toIndex': toIndex,
        }),
      );
}

/// §2.3 — one child slot.
///
/// A slot is a *position*, not a section: [ref], [embedded] and [alias] belong
/// to the slot, and the same section may appear in two slots under two aliases.
class WebworkChildSlot {
  final WebworkSectionHandle _owner;
  final int index;

  WebworkChildSlot._(this._owner, this.index);

  WebworkSection get _parent => _owner._section;
  WebworkDomScope? get _scope => _owner._scope;

  WebworkChild get _child {
    final children = _parent.children;
    if (index >= children.length) {
      throw StateError(
        'Child slot $index of section ${_parent.id} no longer exists.',
      );
    }
    return children[index];
  }

  WebworkSection? get _targetSection {
    final ref = _child.ref;
    if (!ref.isInternal) return null;
    return _owner._document.sections[ref.sectionId];
  }

  /// Whether this slot holds a section the scope leaves out (D35 §4.2).
  ///
  /// Such a slot keeps its **index** — child-slot operations are index-based,
  /// so omitting it would make every later index point at the wrong section —
  /// and carries nothing else: no id, no type, no headline, no content. Its
  /// [ref], [embedded] and [alias] refuse, [target] is null, and it cannot be
  /// removed or moved.
  bool get isOpaque {
    final target = _targetSection;
    return target != null && (_scope?.hides(target) ?? false);
  }

  WebworkChild get _visibleChild {
    if (isOpaque) throw const WebworkDomException('This child slot is opaque.');
    return _child;
  }

  /// The slot's reference, intact even when it resolves to nothing (S3).
  WebworkRef get ref => _visibleChild.ref;
  bool get embedded => _visibleChild.embedded;
  String? get alias => _visibleChild.alias;

  /// The section this slot points at, or null — a value, not a throw (D2
  /// §8.3) — when it is a **broken** reference (its [ref] kept as written,
  /// never repaired: S3), when it points into another document (which a run,
  /// scoped to one document, cannot reach), or when it is [isOpaque].
  ///
  /// The handle's path is the owner's path through this slot.
  WebworkSectionHandle? get target {
    final section = _targetSection;
    if (section == null || isOpaque) return null;
    return WebworkSectionHandle._(
      _owner._document,
      section.id,
      _owner._sink,
      _scope,
      _owner.path.child(_parent.id, index),
    );
  }

  void remove() => _owner._sink.apply(
        WebworkDomCommand(WebworkDomCommandKind.removeChild, {
          'parentId': _parent.id,
          'index': index,
        }),
      );
}

/// Raised when a write through a scoped handle would reach a section the
/// handle does not carry (D35 §4.4).
///
/// Its message names **visibility**, never the reason a section is absent —
/// a refusal that said why would say what is there.
class WebworkDomVisibilityException extends WebworkDomException {
  const WebworkDomVisibilityException()
      : super('The target is not fully visible to this handle.');
}

/// The write half of the D35 §4 proxy: validates each command against the
/// [document] it will apply to, then hands it to [inner].
///
/// Two refusals, and they are different on purpose:
/// * a command that **names** an absent section fails exactly as it would for
///   an id that was never allocated (§4.3);
/// * a command whose **effect** reaches one — deleting, moving or unlinking a
///   subtree that holds it — is a [WebworkDomVisibilityException] (§4.4):
///   Webwork does not half-delete a subtree, and it does not let a caller
///   relocate what it cannot see.
///
/// Used on both sides of the isolate boundary: the worker validates against
/// its replica, and the owner validates again against the real document
/// before it applies — §4.4's re-check on the real model, not a trust in what
/// the worker sent.
class WebworkScopedDomSink implements WebworkDomSink {
  final WebworkDocument document;
  final WebworkDomSink inner;
  final WebworkDomScope scope;

  WebworkScopedDomSink(this.document, this.inner,
      [this.scope = const WebworkDomScope()]);

  @override
  int get mutationCount => inner.mutationCount;

  @override
  void apply(WebworkDomCommand command) {
    _check(command);
    inner.apply(command);
  }

  WebworkSection _present(Object? id) {
    final section = id is String ? document.sections[id] : null;
    if (section == null || scope.hides(section)) {
      throw WebworkDomException('No section with id "$id" in this document.');
    }
    return section;
  }

  WebworkSection? _slotTarget(WebworkSection parent, Object? index) {
    if (index is! int || index < 0 || index >= parent.children.length) {
      return null; // the replay reports a bad index in its own words
    }
    final ref = parent.children[index].ref;
    return ref.isInternal ? document.sections[ref.sectionId] : null;
  }

  void _reachable(WebworkSection? section) {
    if (section != null && !scope.subtreeVisible(section)) {
      throw const WebworkDomVisibilityException();
    }
  }

  void _check(WebworkDomCommand command) {
    final args = command.args;
    switch (command.kind) {
      case WebworkDomCommandKind.save:
        // D32 §2.2: an agent proposes model mutations; committing them to
        // storage is the user's act. The proxy is the agent's handle, so it
        // refuses a save on the owner's side too, whatever reached it.
        throw const WebworkDomException('This handle cannot save.');
      case WebworkDomCommandKind.createSection:
        if (args['parentId'] != null) _present(args['parentId']);
        _creatable(args['type']);
      case WebworkDomCommandKind.deleteSection:
        _reachable(_present(args['id']));
      case WebworkDomCommandKind.instantiateTemplate:
        // A copy reads the whole subtree, so the whole subtree must be
        // visible — the same rule a deletion obeys.
        _reachable(_present(args['templateId']));
        _present(args['parentId']);
      case WebworkDomCommandKind.updateHeadline ||
            WebworkDomCommandKind.updateContent ||
            WebworkDomCommandKind.updateCategories ||
            WebworkDomCommandKind.updateTemplate ||
            WebworkDomCommandKind.restructureSheet:
        _present(args['id']);
      case WebworkDomCommandKind.updateType:
        _present(args['id']);
        _creatable(args['type']);
      case WebworkDomCommandKind.insertChild:
        _present(args['parentId']);
        if (args['documentLocator'] == null) _present(args['sectionId']);
      case WebworkDomCommandKind.removeChild:
        _reachable(_slotTarget(_present(args['parentId']), args['index']));
      case WebworkDomCommandKind.moveChild:
        final from = _present(args['fromParentId']);
        _present(args['toParentId']);
        _reachable(_slotTarget(from, args['fromIndex']));
    }
  }

  /// A scoped handle cannot make a section it would then refuse to show: a
  /// section of a withheld type would vanish from the handle the moment it
  /// existed.
  void _creatable(Object? type) {
    if (type is String &&
        webworkTypeWithholdsContent(WebworkSectionType.parse(type))) {
      throw const WebworkDomVisibilityException();
    }
  }
}
