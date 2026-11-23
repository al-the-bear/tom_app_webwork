/// The D11 §8 annotation panel: comments, anchored todos and sidecar
/// appointments on **one** section, and the only surface from which a comment
/// can be written at all.
///
/// woneprp6 and woneprpb18 made annotations storable, mergeable, shareable and
/// listable. None of that made them writable by a human, and the gap fell
/// hardest on comments: an anchored todo has the checklist and the board, a
/// sidecar appointment has the calendar, a comment has nothing else anywhere.
/// Until this panel existed the GitHub-Issues backend's whole round trip was
/// reachable only from a test.
///
/// **Two rules here are the ones a plausible implementation gets wrong**, and
/// both are about refusing to tidy:
///
/// * §1.2 — resolving a comment collapses it. It is still stored, still
///   listed, still reachable. A panel is exactly where someone would be
///   tempted to make "resolve" mean "remove", and the difference matters
///   because resolution is a claim about a conversation, not about whether the
///   conversation happened.
/// * §7.2 / D2 §4.2 — an annotation whose anchor no longer resolves degrades
///   in **presentation only**. A block that was deleted does not authorise
///   deleting the comment about it; the comment is the more valuable of the
///   two, and the block may come back through an undo or a merge.
///
/// Passwords are restricted rather than unsupported (D10 §7, D11 §8): a
/// password section takes **section-level** annotations, offers no block
/// anchor, and never offers its field contents for quoting.
library;

import 'dart:async';

import 'package:tom_calendar_model/tom_calendar_model.dart';
import 'package:flutter/material.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../shell/app_state.dart';
import 'annotation_editors.dart';

/// Which composer is open, if any.
enum _DraftKind { comment, reply, edit }

class _Draft {
  final _DraftKind kind;

  /// The comment being replied to (reply) or edited (edit).
  final String? targetId;

  const _Draft(this.kind, {this.targetId});
}

/// The annotations of [sectionId] in the document at [documentLocator].
class WebworkSectionAnnotationPanel extends StatefulWidget {
  final String documentLocator;
  final String sectionId;

  /// Renders without any write affordance — what the D5 §5 merge view passes.
  final bool readOnly;

  const WebworkSectionAnnotationPanel({
    super.key,
    required this.documentLocator,
    required this.sectionId,
    this.readOnly = false,
  });

  @override
  State<WebworkSectionAnnotationPanel> createState() =>
      _WebworkSectionAnnotationPanelState();
}

class _WebworkSectionAnnotationPanelState
    extends State<WebworkSectionAnnotationPanel> {
  static const _uuid = Uuid();

  final TextEditingController _body = TextEditingController();
  _Draft? _draft;
  bool _showResolved = false;

  /// The store and section whose annotations this panel last asked for.
  WebworkAnnotationStore? _askedStore;
  String? _askedSection;

  /// Whether the thread asked for through [_ask] has not answered yet.
  ///
  /// A section with no comments and a section whose comments have not
  /// arrived look identical in the bucket, and "no annotations" said while
  /// the answer is unknown is the kind of wrong that gets believed. So the
  /// panel says it is loading until the store answers, and only then reads
  /// the bucket as a fact.
  bool _threadInFlight = false;

  /// The transport failure the store recorded for this section when the
  /// thread was asked for, or null. `loadSection` swallows one into
  /// `offlineFailures` and returns, so success and a swallowed failure arrive
  /// the same way; the panel reads the map after the answer rather than
  /// rendering an empty thread as a fact. Cleared by a retry.
  Object? _threadFailure;

  /// Asks [store] for everything anchored on the section shown (D11 §3).
  ///
  /// A store may know a folder's sections long before it holds what is said
  /// about each: the Issues backend fetches a section's comments on request,
  /// one request per issue. A panel that only read `annotationsFor` showed
  /// nothing of a colleague's comments until the user wrote one of their own,
  /// every mutator being what asked. A store that loads a folder in one act
  /// answers at once.
  ///
  /// Asked once per store and section. A failure is left for the next
  /// question: the store records a transport failure itself (§7.3), and a
  /// section left unloaded is loaded by the first write.
  void _ask(WebworkAnnotationStore store) {
    if (identical(store, _askedStore) && _askedSection == widget.sectionId) {
      return;
    }
    _askedStore = store;
    _askedSection = widget.sectionId;
    _threadInFlight = true;
    _threadFailure = null;
    final section = widget.sectionId;
    // Not `setState`: this runs inside `build`. The flags are read by the
    // same build, and the answer's `setState` below draws the result.
    unawaited(store.loadSection(section).then((_) {
      if (!mounted || section != widget.sectionId) return;
      setState(() {
        _threadInFlight = false;
        // A swallowed transport failure (§7.3) is in the map now; a section
        // whose thread arrived is not.
        _threadFailure = store.offlineFailures[section];
      });
    }, onError: (Object error) {
      // A refusal, which the store rethrows. Kept asked — a refusal refuses
      // identically on every rebuild, and re-asking per frame is a request
      // per frame — and shown; the retry control is the way back.
      if (!mounted || section != widget.sectionId) return;
      setState(() {
        _threadInFlight = false;
        _threadFailure = error;
      });
    }));
  }

  /// Asks again, after a failure. The only path that re-asks: a build never
  /// does, so a dead backend costs one request per section, not one per
  /// frame.
  void _retryThread(WebworkAnnotationStore store) {
    setState(() {
      _askedStore = null;
      _askedSection = null;
    });
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(WebworkSectionAnnotationPanel old) {
    super.didUpdateWidget(old);
    if (old.sectionId != widget.sectionId ||
        old.documentLocator != widget.documentLocator) {
      _threadInFlight = false;
      _threadFailure = null;
    }
    // A composer belongs to the section it was opened on. Carrying a half
    // written comment across a section switch would file it against the wrong
    // anchor, which is the one mistake this panel cannot let a user make.
    if (old.sectionId != widget.sectionId ||
        old.documentLocator != widget.documentLocator) {
      _closeDraft();
    }
  }

  // ── state helpers ────────────────────────────────────────────────────────

  WebworkAppState get _app => WebworkAppState.of(context);

  WebworkSection? get _section => _app
      .workspace
      .documents[widget.documentLocator]
      ?.sections[widget.sectionId];

  bool get _isPassword => _section?.type == WebworkSectionType.password;

  /// The block a new annotation on this section anchors to (D2 §4.1), or null
  /// for a section-level anchor.
  ///
  /// Always null on a password section: D11 §8 gives passwords section-level
  /// annotations only, and honouring a stray selection would be the one way a
  /// field id could end up written into a collaboration file.
  String? get _anchorBlockId {
    if (_isPassword) return null;
    final selection = _app.blockSelection;
    if (selection == null) return null;
    return selection.appliesTo(widget.documentLocator, widget.sectionId)
        ? selection.blockId
        : null;
  }

  /// What a block anchor is shown as: the first line of the same projection
  /// the quote inserts (`webworkSectionPlainText`), clipped — or null for a
  /// block the section resolves but that projects no text.
  ///
  /// The same projection on purpose (D11 §8.1 as amended): a second excerpt
  /// rule would be a second place the two could disagree about what a block
  /// *is*, and the quote is what the user already sees a block rendered as.
  String? _anchorExcerpt(String blockId) {
    final section = _section;
    if (section == null || _isPassword) return null;
    final text = webworkSectionPlainText(section, blockId: blockId);
    final line = text
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (line.isEmpty) return null;
    return line.length <= _excerptLength
        ? line
        : '${line.substring(0, _excerptLength - 1)}…';
  }

  static const _excerptLength = 60;

  /// One sentence naming what an annotation with [blockId] anchors on.
  ///
  /// Three answers, kept distinct because they are three different outcomes
  /// for the user: the section; a block, quoted; a block the section holds
  /// but that has no text to quote (an empty heading, a cell holding only a
  /// formula that computes to nothing). The third is the honest case that
  /// used to read as the first.
  String _anchorSentence(String? blockId) {
    if (blockId == null) return 'Anchors on the section';
    final excerpt = _anchorExcerpt(blockId);
    return excerpt == null
        ? 'Anchors on a block with no text'
        : 'Anchors on “$excerpt”';
  }

  /// The anchor a draft will be written with.
  ///
  /// A **reply** inherits its thread root's anchor rather than taking the
  /// current selection: the thread is one conversation about one place, and a
  /// reply anchored on whatever happened to be selected when it was typed
  /// would badge differently from the comment it answers. An **edit** keeps
  /// the comment's own anchor. Only a new comment reads the selection.
  String? _draftBlockId(_Draft draft) {
    switch (draft.kind) {
      case _DraftKind.comment:
        return _anchorBlockId;
      case _DraftKind.reply:
      case _DraftKind.edit:
        final store = _app.annotationsFor(widget.documentLocator);
        return store
            ?.annotationsFor(widget.sectionId)
            .comments
            .where((c) => c.id == draft.targetId)
            .firstOrNull
            ?.blockId;
    }
  }

  void _closeDraft() {
    _body.clear();
    _draft = null;
  }

  DateTime get _now => DateTime.now().toUtc();

  /// Applies [write] and pushes it through to the backend.
  ///
  /// The flush is not optional. The store's mutators are write-behind: they
  /// mark the section dirty and emit, and nothing else. A comment that only
  /// ever reached memory is a comment the user believes they filed and nobody
  /// will ever see — and §7.3 is explicit that an undeliverable write is
  /// *journalled*, not dropped, so flushing is what gets it as far as the
  /// journal on a bad network too.
  Future<void> _write(
    WebworkAnnotationStore store,
    Future<WebworkAnnotationEdit?> Function() write,
  ) async {
    // Resolved **before** the first await, and guarded, because a write can
    // outlive the panel. On the Issues backend a write is a multi-second
    // network round trip, so a user who switches section or closes the tab
    // while one is in flight unmounts this state — and `_app` reads
    // `context`, which throws once that has happened. Found by driving the
    // panel against a real repository (`woneprpc66`); against an in-memory
    // store the window is too small to hit.
    //
    // A panel that is already gone loses its history entry rather than
    // throwing. That is the right way round: the write itself still happens
    // and still flushes, and an exception out of an async gap would take the
    // flush with it.
    // Both resolved here, and neither read again after the awaits below:
    // `_app` reads `context`, which throws once this state is gone, and the
    // lint that catches a `context` across an async gap does not see a read
    // through a getter (woneprpd80).
    final app = mounted ? _app : null;
    final undo = app?.undoFor(widget.documentLocator);
    final edit = await write();
    // Null is "nothing changed", which the D11 §7.2 stamp makes a real answer
    // rather than a tidy one: an identical rewrite would move this device
    // ahead of a remote edit it never saw. No write, no flush, and no history
    // entry for something nobody did.
    if (edit == null) return;
    // Recorded before the flush, because the history describes what happened
    // to the annotation and not whether it reached the backend — §7.3's whole
    // point is that those are different questions.
    undo?.recordAnnotation(edit);
    try {
      await store.flush();
    } catch (error) {
      // Applied locally, not delivered — D11 §7.3's two questions, kept apart
      // here as they are on the reversal. Thrown, this reached the button's
      // handler as an unhandled async error and the user saw nothing at all.
      app?.annotations?.reportDeliveryFailure(
        store.scope,
        webworkAnnotationDeliveryNotice(
          scope: store.scope.folder,
          sectionId: widget.sectionId,
          label: edit.label,
          error: error,
        ),
      );
    }
    // Whether the write was delivered, held for a rate limit or journalled
    // offline, the indicator and the loop both read the store again: a flush
    // that began a pause is a wait the timer must wake for.
    app?.annotations?.refresh();
    if (mounted) setState(() {});
  }

  /// Who a new annotation is attributed to — the D3 §1.2 identity, never a
  /// typed-in name.
  ///
  /// Non-null wherever a write is possible, because the store a write goes to
  /// *is* `annotations.storeFor(...)`: a panel with no controller has no store
  /// and renders no composer. This used to fall back to the string `unknown`,
  /// which was unreachable — and would have been the wrong answer if it were
  /// not, because a comment attributed to nobody goes into a shared
  /// collaboration file and cannot be corrected afterwards.
  String get _author => _app.annotations!.author;

  // ── build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final app = _app;
    final theme = Theme.of(context);
    final store = app.annotationsFor(widget.documentLocator);
    if (store == null) {
      return _notice(theme, 'Collaboration is not configured for this folder.');
    }
    _ask(store);

    final bucket = store.annotationsFor(widget.sectionId);
    // D2 §4.2: a block anchor is orphaned exactly when the section no longer
    // holds the unit it names — asked of `webworkSectionHasBlock`, the one
    // per-type answer the editors and the projection use. A section that is
    // gone holds nothing, so every block anchor on it is orphaned and shown
    // degraded, never dropped.
    final section = _section;
    bool anchors(String blockId) =>
        section != null && webworkSectionHasBlock(section, blockId);

    return Column(
      key: const Key('webwork-section-annotations'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(theme, store, app),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              if (_draft != null) _composer(theme, store),
              ..._comments(theme, store, bucket, anchors),
              ..._todos(theme, store, bucket, app.annotationEditors, anchors),
              ..._appointments(theme, store, bucket, app.annotationEditors),
              // Three states a reader must be able to tell apart: the thread
              // is still coming, the thread could not be fetched, and the
              // thread arrived and holds nothing.
              if (_threadInFlight)
                Padding(
                  key: const Key('webwork-annotations-loading'),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Loading comments…',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ),
                )
              else if (_threadFailure != null)
                Padding(
                  key: const Key('webwork-annotations-failed'),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.cloud_off,
                        size: 14,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'The collaboration backend could not be reached; '
                          'comments may be missing.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      TextButton(
                        key: const Key('webwork-annotations-retry'),
                        onPressed: () => _retryThread(store),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              else if (bucket.isEmpty && _draft == null)
                Padding(
                  key: const Key('webwork-annotations-none'),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No annotations on this section.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _notice(ThemeData theme, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic),
      ),
    ),
  );

  Widget _header(
    ThemeData theme,
    WebworkAnnotationStore store,
    WebworkAppState app,
  ) {
    final editors = app.annotationEditors;
    final blockId = _anchorBlockId;
    final headline = _section?.headline.trim() ?? '';
    // The title says which section the panel is about and the line under it
    // what a new annotation attaches to. They are kept apart so that the
    // actions beside the title cut neither: at the side panel's width the
    // anchor sentence does not fit beside three buttons.
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  headline.isEmpty ? 'Untitled section' : headline,
                  key: const Key('webwork-annotation-title'),
                  style: theme.textTheme.titleSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const Key('webwork-annotation-add-comment'),
                tooltip: 'Add a comment',
                iconSize: 18,
                icon: const Icon(Icons.add_comment_outlined),
                onPressed: widget.readOnly
                    ? null
                    : () => setState(() {
                        _body.clear();
                        _draft = const _Draft(_DraftKind.comment);
                      }),
              ),
              IconButton(
                key: const Key('webwork-annotation-add-todo'),
                tooltip: 'Add a todo',
                iconSize: 18,
                icon: const Icon(Icons.add_task),
                // Disabled with no editor registered: a todo created here
                // would be one nothing in this build can edit.
                onPressed: widget.readOnly || editors.todoBuilder == null
                    ? null
                    : () => _addTodo(store),
              ),
              IconButton(
                key: const Key('webwork-annotation-add-appointment'),
                tooltip: 'Add an appointment',
                iconSize: 18,
                icon: const Icon(Icons.event_outlined),
                onPressed: widget.readOnly || editors.appointmentEditor == null
                    ? null
                    : () => _addAppointment(store, editors.appointmentEditor!),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(
              // What a new annotation will attach to, said before the draft
              // opens: the cases where an editor deliberately declines to
              // report — an unstamped block, an empty cell, another section's
              // calendar row — are exactly where a user expects block
              // precision and would otherwise not learn they are not getting
              // it until the comment was already filed.
              _anchorSentence(blockId),
              key: const Key('webwork-annotation-anchor'),
              style: theme.textTheme.labelSmall,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  // ── comments (§1.2) ──────────────────────────────────────────────────────

  Widget _composer(ThemeData theme, WebworkAnnotationStore store) {
    final draft = _draft!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The anchor **this draft** will be written with — which for a reply
          // or an edit is the thread's, not the selection's.
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              _anchorSentence(_draftBlockId(draft)),
              key: const Key('webwork-comment-draft-anchor'),
              style: theme.textTheme.labelSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextField(
            key: const Key('webwork-comment-draft'),
            controller: _body,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              hintText: switch (draft.kind) {
                _DraftKind.comment => 'Comment…',
                _DraftKind.reply => 'Reply…',
                _DraftKind.edit => 'Edit comment…',
              },
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              // The quote affordance is offered on the *type*, not on whether
              // something happens to be selected. Making it conditional on a
              // selection would let the password restriction pass by accident
              // on any section nobody had clicked into.
              if (!_isPassword)
                TextButton.icon(
                  key: const Key('webwork-annotation-quote'),
                  icon: const Icon(Icons.format_quote, size: 16),
                  label: const Text('Quote'),
                  onPressed: () => _quote(),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => setState(_closeDraft),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('webwork-comment-submit'),
                onPressed: () => _submitComment(store),
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Inserts the anchored text into the draft as a quotation.
  ///
  /// Never reachable on a password section — the button does not exist there —
  /// so there is no path by which a `Password` or `UserName` value can be
  /// copied into a comment body and from there into a collaboration file
  /// (D10 §7).
  void _quote() {
    final section = _section;
    final draft = _draft;
    if (section == null || _isPassword || draft == null) return;
    final blockId = _draftBlockId(draft);
    final quoted = blockId == null
        ? section.headline
        : webworkSectionPlainText(section, blockId: blockId);
    if (quoted.isEmpty) return;
    final prefix = quoted.split('\n').map((line) => '> $line').join('\n');
    _body.text = _body.text.isEmpty ? '$prefix\n' : '$prefix\n${_body.text}';
    setState(() {});
  }

  Future<void> _submitComment(WebworkAnnotationStore store) async {
    final draft = _draft;
    final body = _body.text.trim();
    if (draft == null || body.isEmpty) return;
    final author = _author;
    final blockId = _draftBlockId(draft);

    setState(_closeDraft);
    await _write(store, () async {
      switch (draft.kind) {
        case _DraftKind.edit:
          final existing = store
              .annotationsFor(widget.sectionId)
              .comments
              .where((c) => c.id == draft.targetId)
              .firstOrNull;
          if (existing == null) return null;
          return WebworkCommentEdit.update(
            store,
            widget.sectionId,
            existing.copyWith(body: body),
            editedAt: _now,
            editor: author,
          );
        case _DraftKind.comment:
        case _DraftKind.reply:
          return WebworkCommentEdit.add(
            store,
            widget.sectionId,
            WebworkComment(
              id: _uuid.v4(),
              created: _now,
              author: author,
              blockId: blockId,
              body: body,
              replyTo: draft.targetId,
            ),
            label: draft.kind == _DraftKind.reply ? 'Reply' : 'Add comment',
          );
      }
    });
  }

  List<Widget> _comments(
    ThemeData theme,
    WebworkAnnotationStore store,
    WebworkSectionAnnotations bucket,
    bool Function(String blockId) anchors,
  ) {
    final all = WebworkComment.sorted(bucket.comments);
    if (all.isEmpty) return const [];
    final byId = {for (final c in all) c.id: c};

    /// The **thread root** of [c]: the first ancestor with no `replyTo`.
    ///
    /// §1.2 makes the thread flat and one level deep, so a reply to a reply is
    /// not a second level — it is a reply to the same thread, and is walked up
    /// to that thread's root rather than being nested further. A `replyTo`
    /// that does not resolve stops the walk, which is what makes an orphaned
    /// reply degrade to a top-level comment instead of vanishing.
    String rootOf(WebworkComment c) {
      var current = c;
      final seen = <String>{current.id};
      while (current.replyTo != null) {
        final parent = byId[current.replyTo];
        // Unresolvable parent, or a cycle a hostile file could contain: this
        // is as far up as the thread goes.
        if (parent == null || !seen.add(parent.id)) break;
        current = parent;
      }
      return current.id;
    }

    // Every comment lands in exactly one place, decided by its thread root.
    //
    // - An **open** root heads an open thread; its open replies sit under it,
    //   and its resolved replies go behind the disclosure, as before.
    // - A **resolved** root heads a resolved thread behind the disclosure,
    //   with **all** of its replies under it — an open one included, drawn
    //   marked open. That reply used to be drawn nowhere: it was not a root,
    //   so the open list skipped it, and it was not resolved, so the resolved
    //   list skipped it too (D11 §1.2, §8.1 rule 2).
    final roots = all.where((c) => rootOf(c) == c.id).toList();
    final repliesByRoot = <String, List<WebworkComment>>{};
    for (final c in all) {
      final root = rootOf(c);
      if (root != c.id) repliesByRoot.putIfAbsent(root, () => []).add(c);
    }
    final openRoots = roots.where((r) => !r.resolved).toList();
    final resolvedRoots = roots.where((r) => r.resolved).toList();
    final resolvedReplies = [
      for (final r in openRoots)
        ...?repliesByRoot[r.id]?.where((c) => c.resolved),
    ];
    final resolvedCount = all.where((c) => c.resolved).length;
    final openInResolved = [
      for (final r in resolvedRoots)
        ...?repliesByRoot[r.id]?.where((c) => !c.resolved),
    ].length;

    _CommentTile tile(WebworkComment c, {required bool isReply}) =>
        _CommentTile(
          comment: c,
          isReply: isReply,
          // Only a reply can be open inside a resolved thread; the root is
          // what made the thread resolved.
          openInResolvedThread: isReply &&
              !c.resolved &&
              (byId[rootOf(c)]?.resolved ?? false),
          orphanedAnchor: _isOrphaned(c, anchors),
          anchorExcerpt: _excerptOf(c.blockId),
          readOnly: widget.readOnly,
          // A resolved comment is reopened before it is edited, so its text
          // cannot change under a thread somebody closed.
          onEdit: c.resolved
              ? null
              : () => setState(() {
                    _body.text = c.body;
                    _draft = _Draft(_DraftKind.edit, targetId: c.id);
                  }),
          // Replying is offered on an open thread's root only: a reply joins
          // the root's thread anyway (§1.2), and replying to a resolved thread
          // would add an open comment nobody sees until they expand it.
          onReply: isReply || c.resolved
              ? null
              : () => setState(() {
                    _body.clear();
                    _draft = _Draft(_DraftKind.reply, targetId: c.id);
                  }),
          onResolve: () => _write(
            store,
            () => WebworkCommentEdit.update(
              store,
              widget.sectionId,
              c.copyWith(resolved: !c.resolved),
              editedAt: _now,
              editor: _author,
              label: c.resolved ? 'Reopen comment' : 'Resolve comment',
            ),
          ),
          onDelete: () => _write(
            store,
            () => WebworkCommentEdit.remove(store, widget.sectionId, c.id),
          ),
        );

    return [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 2),
        child: Text('Comments', style: theme.textTheme.labelSmall),
      ),
      for (final root in openRoots) ...[
        tile(root, isReply: false),
        for (final reply in repliesByRoot[root.id] ?? const <WebworkComment>[])
          if (!reply.resolved) tile(reply, isReply: true),
      ],
      if (resolvedRoots.isNotEmpty || resolvedReplies.isNotEmpty)
        // Collapsed, never removed (§1.2). Expanding has to bring it back, or
        // "collapsed" is indistinguishable from a deletion the user cannot
        // undo. The title counts the open replies inside resolved threads,
        // because "3 resolved" over a thread that still has an open question
        // in it would say there is nothing left to read.
        ExpansionTile(
          key: const Key('webwork-resolved-comments'),
          initiallyExpanded: _showResolved,
          onExpansionChanged: (value) => _showResolved = value,
          tilePadding: EdgeInsets.zero,
          title: Text(
            '$resolvedCount resolved'
            '${openInResolved == 0 ? '' : ' · $openInResolved open '
                '${openInResolved == 1 ? 'reply' : 'replies'}'}',
            key: const Key('webwork-resolved-comments-title'),
            style: theme.textTheme.labelSmall,
          ),
          children: [
            for (final root in resolvedRoots) ...[
              tile(root, isReply: false),
              for (final reply
                  in repliesByRoot[root.id] ?? const <WebworkComment>[])
                tile(reply, isReply: true),
            ],
            for (final reply in resolvedReplies) tile(reply, isReply: false),
          ],
        ),
    ];
  }

  static bool _isOrphaned(
    WebworkComment c,
    bool Function(String blockId) anchors,
  ) =>
      c.blockId != null && !anchors(c.blockId!);

  String? _excerptOf(String? blockId) =>
      blockId == null ? null : _anchorExcerpt(blockId);

  // ── todos (§1.3) ─────────────────────────────────────────────────────────

  Future<void> _addTodo(WebworkAnnotationStore store) => _write(
    store,
    () => WebworkTodoAnnotationEdit.add(
      store,
      widget.sectionId,
      WebworkAnnotatedTodo(
        // Created today by the panel's author (D8 §2.1), as the envelope is.
        todo: TomItem(id: _uuid.v4(), headline: '')
          ..recordCreation(
            on: _now,
            author: TomIdentity.attributionOf(_author),
          ),
        envelope: WebworkAnnotationEnvelope(
          created: _now,
          author: _author,
          blockId: _anchorBlockId,
        ),
      ),
    ),
  );

  List<Widget> _todos(
    ThemeData theme,
    WebworkAnnotationStore store,
    WebworkSectionAnnotations bucket,
    WebworkAnnotationEditorRegistry editors,
    bool Function(String blockId) anchors,
  ) {
    final todos = WebworkAnnotatedTodo.sorted(bucket.todos);
    if (todos.isEmpty) return const [];
    final builder = editors.todoBuilder;

    return [
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 2),
        child: Text('Todos', style: theme.textTheme.labelSmall),
      ),
      for (final annotated in todos)
        Row(
          children: [
            if (annotated.envelope.blockId != null)
              anchors(annotated.envelope.blockId!)
                  ? _AnchorBadge(
                      id: annotated.id,
                      excerpt: _excerptOf(annotated.envelope.blockId),
                    )
                  : _OrphanBadge(id: annotated.id),
            Expanded(
              // A build with no registered editor still *shows* the todo:
              // hiding an annotation is the one thing §7.2 rules out, and an
              // unwired editor is a build decision, not a reason to pretend
              // the annotation is not there.
              child: builder == null
                  ? Text(
                      annotated.todo.headline.isEmpty
                          ? '(untitled)'
                          : annotated.todo.headline,
                      style: theme.textTheme.bodySmall,
                    )
                  : builder(
                      context,
                      WebworkAnnotationTodoContext(
                        todo: annotated.todo,
                        readOnly: widget.readOnly,
                        section: _section,
                        author: TomIdentity.attributionOf(_author),
                        onChanged: (edited) => _write(
                          store,
                          () => WebworkTodoAnnotationEdit.update(
                            store,
                            widget.sectionId,
                            annotated.withTodo(edited),
                            editedAt: _now,
                            editor: _author,
                          ),
                        ),
                      ),
                    ),
            ),
            // Deletion is the panel's, not the editor's: the injected row
            // edits a todo *value*, while removing an annotation is a store
            // mutation the editor has no business being able to perform.
            IconButton(
              key: Key('webwork-annotated-todo-delete-${annotated.id}'),
              tooltip: 'Remove this todo',
              iconSize: 16,
              icon: const Icon(Icons.close),
              onPressed: widget.readOnly
                  ? null
                  : () => _write(
                      store,
                      () => WebworkTodoAnnotationEdit.remove(
                        store,
                        widget.sectionId,
                        annotated.id,
                      ),
                    ),
            ),
          ],
        ),
    ];
  }

  // ── appointments (§1.4) ──────────────────────────────────────────────────

  Future<void> _addAppointment(
    WebworkAnnotationStore store,
    WebworkAnnotationAppointmentEditor edit,
  ) async {
    // The app's clock: "now" and the frame it is created in are what the
    // calendar surfaces read too (D9 §3.5).
    final clock = _app.clock;
    final now = clock.now().toUtc();
    final start = DateTime.utc(now.year, now.month, now.day, now.hour);
    final draft = CalendarAppointment(
      id: _uuid.v4(),
      title: '',
      start: start,
      end: start.add(const Duration(hours: 1)),
      createdIn:
          CalendarAppointment.encodeOffset(clock.frame.offsetAt(start)),
    );
    final result = await edit(context, draft);
    if (result == null) return;
    await _write(
      store,
      () =>
          WebworkAppointmentAnnotationEdit.add(store, widget.sectionId, result),
    );
  }

  List<Widget> _appointments(
    ThemeData theme,
    WebworkAnnotationStore store,
    WebworkSectionAnnotations bucket,
    WebworkAnnotationEditorRegistry editors,
  ) {
    final appointments = List.of(bucket.appointments)
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.id.compareTo(b.id);
      });
    if (appointments.isEmpty) return const [];
    final edit = editors.appointmentEditor;

    return [
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 2),
        child: Text('Appointments', style: theme.textTheme.labelSmall),
      ),
      for (final appointment in appointments)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            appointment.title.isEmpty ? '(untitled)' : appointment.title,
            style: theme.textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            calendarDescribeTimes(appointment, local: _app.clock.frame),
            style: theme.textTheme.labelSmall,
          ),
          onTap: widget.readOnly || edit == null
              ? null
              : () => _editAppointment(store, edit, appointment),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('webwork-appointment-edit-${appointment.id}'),
                tooltip: 'Edit',
                iconSize: 16,
                icon: const Icon(Icons.edit_outlined),
                onPressed: widget.readOnly || edit == null
                    ? null
                    : () => _editAppointment(store, edit, appointment),
              ),
              IconButton(
                key: Key('webwork-appointment-delete-${appointment.id}'),
                tooltip: 'Remove',
                iconSize: 16,
                icon: const Icon(Icons.close),
                onPressed: widget.readOnly
                    ? null
                    : () => _write(
                        store,
                        () => WebworkAppointmentAnnotationEdit.remove(
                          store,
                          widget.sectionId,
                          appointment.id,
                        ),
                      ),
              ),
            ],
          ),
        ),
    ];
  }

  Future<void> _editAppointment(
    WebworkAnnotationStore store,
    WebworkAnnotationAppointmentEditor edit,
    CalendarAppointment appointment,
  ) async {
    // A detached copy, so a cancelled edit has changed nothing. The model is
    // mutable and the id is the store's update key: handing over the live
    // instance would apply the edit before the user pressed Save.
    final result = await edit(context, appointment.copy());
    if (result == null) return;
    await _write(
      store,
      () => WebworkAppointmentAnnotationEdit.update(
        store,
        widget.sectionId,
        result,
      ),
    );
  }
}

/// One comment: body, provenance, and the four actions §1.2 defines.
class _CommentTile extends StatelessWidget {
  final WebworkComment comment;
  final bool isReply;

  /// An open reply inside a resolved thread — drawn under its root behind the
  /// disclosure, and marked, so it reads as the open question it is.
  final bool openInResolvedThread;
  final bool orphanedAnchor;

  /// The anchored block's first line, or null: for a section-level comment,
  /// an orphaned one, or a block with no text.
  final String? anchorExcerpt;
  final bool readOnly;
  final VoidCallback? onEdit;
  final VoidCallback? onReply;
  final VoidCallback onResolve;
  final VoidCallback onDelete;

  const _CommentTile({
    required this.comment,
    required this.isReply,
    this.openInResolvedThread = false,
    required this.orphanedAnchor,
    this.anchorExcerpt,
    required this.readOnly,
    required this.onEdit,
    required this.onReply,
    required this.onResolve,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: Key('webwork-comment-${isReply ? 'reply-' : ''}${comment.id}'),
      padding: EdgeInsets.fromLTRB(isReply ? 16 : 0, 4, 0, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // A block-anchored comment is told apart from a section-level
              // one in the list, and an orphaned anchor from both: three
              // outcomes, three renderings, none of them silent.
              if (orphanedAnchor)
                _OrphanBadge(id: comment.id)
              else if (comment.blockId != null)
                _AnchorBadge(id: comment.id, excerpt: anchorExcerpt),
              Expanded(
                child: Text(
                  // The author stays the author; an edit by somebody else is
                  // named beside it (D11 §8.1 rule 7).
                  comment.editedBy == null || comment.editedBy == comment.author
                      ? comment.author
                      : '${comment.author} · edited by ${comment.editedBy}',
                  key: Key('webwork-comment-author-${comment.id}'),
                  style: theme.textTheme.labelSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (openInResolvedThread)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(
                    'Open',
                    key: Key('webwork-comment-open-in-resolved-${comment.id}'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
              if (!readOnly) ...[
                if (onReply != null)
                  IconButton(
                    key: Key('webwork-comment-reply-to-${comment.id}'),
                    tooltip: 'Reply',
                    iconSize: 14,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.reply),
                    onPressed: onReply,
                  ),
                if (onEdit != null)
                  IconButton(
                    key: Key('webwork-comment-edit-${comment.id}'),
                    tooltip: 'Edit',
                    iconSize: 14,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: onEdit,
                  ),
                IconButton(
                  key: Key('webwork-comment-resolve-${comment.id}'),
                  tooltip: comment.resolved ? 'Reopen' : 'Resolve',
                  iconSize: 14,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    comment.resolved
                        ? Icons.check_circle
                        : Icons.check_circle_outline,
                  ),
                  onPressed: onResolve,
                ),
                IconButton(
                  key: Key('webwork-comment-delete-${comment.id}'),
                  tooltip: 'Delete',
                  iconSize: 14,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: onDelete,
                ),
              ],
            ],
          ),
          Text(comment.body, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Marks an annotation anchored on a block the section still holds, and says
/// which: the block's first line, as the quote would render it.
class _AnchorBadge extends StatelessWidget {
  final String id;
  final String? excerpt;

  const _AnchorBadge({required this.id, required this.excerpt});

  @override
  Widget build(BuildContext context) => Tooltip(
    key: Key('webwork-anchor-block-$id'),
    message: excerpt == null
        ? 'Anchored on a block with no text.'
        : 'Anchored on “$excerpt”',
    child: Icon(
      Icons.link,
      size: 14,
      color: Theme.of(context).colorScheme.primary,
    ),
  );
}

/// Marks an annotation whose block anchor no longer resolves.
///
/// A badge, not a filter: the annotation is rendered in full beside it. §7.2
/// and D2 §4.2 make degradation a *presentation* concern, and a panel that
/// hid the orphans would be indistinguishable, to the user, from one that had
/// deleted them.
class _OrphanBadge extends StatelessWidget {
  final String id;

  const _OrphanBadge({required this.id});

  @override
  Widget build(BuildContext context) => Tooltip(
    key: Key('webwork-anchor-orphaned-$id'),
    message: 'The block this was anchored on no longer exists.',
    child: Icon(
      Icons.link_off,
      size: 14,
      color: Theme.of(context).colorScheme.tertiary,
    ),
  );
}
