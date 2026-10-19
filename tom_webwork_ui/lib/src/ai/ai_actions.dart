import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import '../controller/workspace_controller.dart';
import '../shell/app_state.dart';
import '../shell/created_section_notice.dart';
import 'agent_run_dialog.dart';
import 'ai_controller.dart';
import 'encrypted_runs.dart';
import 'trail/session_picker.dart';

/// The D13 §5 integration points wave 1 ships.
///
/// **Semantic search is deliberately not a member.** §6's no-embed branch is
/// the wave-1 branch rather than a fallback (D-WONEPRP8-5), so the affordance
/// must be absent — and absent is expressed by there being no enum value to
/// build a menu item from, not by a runtime `if` that a later edit could flip.
enum WebworkAiAction {
  /// §5.1 — generate or expand the section's text-bearing body.
  generate,

  /// §5.2 — "help complete this task" over one todo item.
  todoExecution,

  /// §5.3 — suggest categories from the document's existing vocabulary.
  categorize,

  /// §5.5 — summarize the subtree. Previewed and copied out, never written.
  summarize,

  /// D35 §7.4 — an agent run over the open documents, through the tool
  /// binding. Present only when the provider reports `canUseTools` (§7.3).
  agent,
}

extension on WebworkAiAction {
  String get label => switch (this) {
    WebworkAiAction.generate => 'Generate content…',
    WebworkAiAction.todoExecution => 'Help complete task…',
    WebworkAiAction.categorize => 'Suggest categories…',
    WebworkAiAction.summarize => 'Summarize…',
    WebworkAiAction.agent => 'Ask the agent…',
  };

  String get menuKey => switch (this) {
    WebworkAiAction.generate => 'webwork-ai-generate',
    WebworkAiAction.todoExecution => 'webwork-ai-todo',
    WebworkAiAction.categorize => 'webwork-ai-categorize',
    WebworkAiAction.summarize => 'webwork-ai-summarize',
    WebworkAiAction.agent => 'webwork-ai-agent',
  };

  WebworkAiTask get task => switch (this) {
    WebworkAiAction.generate => WebworkAiTask.generate,
    WebworkAiAction.todoExecution => WebworkAiTask.todoExecution,
    WebworkAiAction.categorize => WebworkAiTask.categorize,
    WebworkAiAction.summarize => WebworkAiTask.summarize,
    WebworkAiAction.agent => WebworkAiTask.agent,
  };

  /// Whether accepting the answer writes into **this** section.
  ///
  /// False for §5.5 alone, and the reason survives now that the structural
  /// write exists: a summary is *about* a section, so it is never written into
  /// the one it describes. The spec says so in its own words — the summary "is
  /// **not** auto-written" — and the D2 §2.3 `createSection` path it does take
  /// puts it in a **sibling**, under its own button.
  bool get isApplicable =>
      this != WebworkAiAction.summarize && this != WebworkAiAction.agent;

  /// The undo entry an accepted answer becomes.
  String get undoLabel => switch (this) {
    WebworkAiAction.generate => 'Generate content',
    WebworkAiAction.summarize => 'Insert summary',
    _ => label,
  };

  String prompt(WebworkSection section) => switch (this) {
    WebworkAiAction.generate =>
      'Write the next paragraphs of the section "${section.headline}". '
          'Answer with prose only, one paragraph per line.',
    WebworkAiAction.todoExecution =>
      'Draft the content this task asks for. Answer with the draft only.',
    WebworkAiAction.categorize =>
      'Suggest up to five categories for this section. Answer with a '
          'single comma-separated line of plain names. Never use the "+" '
          'or "-" inheritance prefixes.',
    WebworkAiAction.summarize =>
      'Summarize this section and everything beneath it.',
    // The user writes the instruction; the agent dialog asks for it.
    WebworkAiAction.agent => '',
  };
}

/// The §5 actions for the section a tab has open, as one menu.
///
/// Two different kinds of "not offered" live here, and keeping them distinct is
/// the whole §8 discipline:
///
///  * **Disabled** — the gate is shut but may open. The button stays, so the
///    user learns the capability exists and that something is currently wrong
///    with it.
///  * **Absent** — the action could never apply to this section. A password
///    section drops the entire menu (§4 is structural: there is no surface from
///    which a secret could be sent), and a type with no text-bearing body drops
///    the generate item alone.
///
/// What never happens is the third thing: an enabled action that fails when
/// pressed.
class WebworkAiActionButton extends StatelessWidget {
  final WebworkTab tab;

  const WebworkAiActionButton({super.key, required this.tab});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final doc = app.workspace.documentFor(tab);
    final section = app.workspace.sectionFor(tab);
    if (doc == null || section == null) return const SizedBox.shrink();
    if (section.type == WebworkSectionType.password) {
      return const SizedBox.shrink();
    }

    final actions = <WebworkAiAction>[
      if (webworkSectionAcceptsGeneratedText(section.type))
        WebworkAiAction.generate,
      if (section.type == WebworkSectionType.todo)
        WebworkAiAction.todoExecution,
      WebworkAiAction.categorize,
      WebworkAiAction.summarize,
      // D35 §7.3, §10: absent, not disabled, for a provider that cannot use
      // tools or with `agentTools.enabled` off — no later edit can make it a
      // control that fails when pressed.
      if (app.ai.canUseAgentTools) WebworkAiAction.agent,
    ];

    final ai = app.ai;
    // The D13 §4.2 gate, not the app-wide one: a document may opt out of AI
    // while the transport is perfectly reachable, and §4.2 makes that opt-out
    // disable **all** AI features for that document.
    final available = ai.isAvailableFor(doc, locator: tab.documentLocator);
    return PopupMenuButton<WebworkAiAction>(
      key: const Key('webwork-action-ai'),
      enabled: available,
      // The reason, not a restatement of the gate. "No provider is reachable"
      // was true of a missing Node runtime, an unstarted CLI server and a
      // build with no AI at all, and actionable for none of them — and the
      // wave-1 default is the one it served worst: a CLI server does not start
      // with VS Code, so the ordinary developer machine has a running editor,
      // ten closed ports, and a greyed-out button that blamed "no provider".
      tooltip: available
          ? 'AI actions'
          : ai.unavailableReasonFor(doc, locator: tab.documentLocator) ??
                'AI is unavailable.',
      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
      // Compact, because the frame bar's height is the editor body's loss: an
      // icon button at its default 48 px tap target is taller than the compact
      // segmented toggle beside it, so it would raise the bar and take those
      // pixels off every content view below — which is exactly what a 3 px
      // calendar overflow was.
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(32, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      itemBuilder: (context) => [
        for (final action in actions)
          PopupMenuItem(
            key: Key(action.menuKey),
            value: action,
            child: Text(action.label),
          ),
      ],
      onSelected: (action) => action == WebworkAiAction.agent
          ? showWebworkAgentRun(
              context,
              locator: tab.documentLocator,
              sectionId: section.id,
            )
          : showWebworkAiAction(
              context,
              locator: tab.documentLocator,
              sectionId: section.id,
              action: action,
            ),
    );
  }
}

/// D13 §3 context for [sectionId] of [document], open under [locator], as
/// every AI request in the shell builds it.
///
/// One function so the §5 points and the agent run cannot differ in what they
/// send: the same assembler, the same budget, and the same §4.2 context
/// resolver ([WebworkAiController.contextResolver]) — so a `$ref` into a
/// document whose AI state is off contributes nothing and is listed in the
/// metadata as excluded.
WebworkAiAssembledContext webworkAssembleAiContext(
  WebworkAppState app,
  WebworkDocument document,
  String sectionId,
) => WebworkAiContextAssembler().assemble(
  document,
  sectionId,
  // D13 §3's context is the section *and its descendants*, which reach
  // across documents like any other subtree.
  resolver: app.ai.contextResolver(app.resolver),
  maxContextTokens: app.ai.provider.capabilities.maxContextTokens,
);

/// D13 §5.3's vocabulary for a section of the document open under [locator]:
/// the categories already used in that document **and in the folder's other
/// documents**, sorted.
///
/// "The folder's documents" are the **open** documents in the same D11 §4.1
/// folder — the one rule that already says which folder a document sits in
/// (`WebworkAnnotationScope.forDocument`), and the same one the §4.2 folder
/// switch reads. Open, because assembly is pure (§3): a request does not go
/// to storage to list a folder. A document whose effective AI state is off
/// contributes nothing — its categories are its content, and §4.2 sends none
/// of it. Inheritance operators are not vocabulary (D2 §3), so `+`/`-` forms
/// are left out.
List<String> webworkCategoryVocabulary(WebworkAppState app, String locator) {
  final folder = WebworkAnnotationScope.forDocument(locator).folder;
  final names = <String>{};
  for (final entry in app.workspace.documents.entries) {
    if (WebworkAnnotationScope.forDocument(entry.key).folder != folder) {
      continue;
    }
    if (!app.ai.switchFor(entry.value, locator: entry.key).isOn) continue;
    for (final section in entry.value.sections.values) {
      names.addAll(section.categories);
    }
  }
  names.removeWhere((c) => c.startsWith('+') || c.startsWith('-'));
  return names.toList()..sort();
}

/// Runs [action] over a section and previews the answer before anything is
/// written (§7: nothing mutates until the user accepts).
///
/// The app state is read **here** and re-provided inside the route, for the
/// reason [showWebworkMergeView] documents: `showDialog` mounts its subtree
/// under the root navigator's overlay, which sits *above* the
/// [WebworkAppScope] the shell installs inside `MaterialApp.home`, so a lookup
/// from inside the route finds nothing. Re-providing also keeps the dialog
/// listening to the same state, which is what lets the preview reflect an edit
/// that landed underneath it.
Future<void> showWebworkAiAction(
  BuildContext context, {
  required String locator,
  required String sectionId,
  required WebworkAiAction action,
}) {
  final state = WebworkAppState.of(context);
  return showDialog<void>(
    context: context,
    builder: (_) => WebworkAppScope(
      state: state,
      child: _AiActionDialog(
        locator: locator,
        sectionId: sectionId,
        action: action,
      ),
    ),
  );
}

class _AiActionDialog extends StatefulWidget {
  final String locator;
  final String sectionId;
  final WebworkAiAction action;

  const _AiActionDialog({
    required this.locator,
    required this.sectionId,
    required this.action,
  });

  @override
  State<_AiActionDialog> createState() => _AiActionDialogState();
}

/// One request through D13 §7's [WebworkPreviewThenApply] — the mechanism the
/// agent run goes through too. The completion is the proposal: it streams
/// into the dialog as it arrives (§2.1), the user decides on the whole of it,
/// and an accepted answer is written inside the run's group, so it is one
/// undo entry. Closing the dialog is the rejection, and it cancels a request
/// still in flight.
class _AiActionDialogState extends State<_AiActionDialog> {
  WebworkAppState? _app;

  /// The text received so far, while the completion streams.
  String _streamed = '';

  /// The whole answer, once the completion has ended.
  String? _answer;

  /// The sentence shown for a failed request — never the error itself.
  String? _error;

  /// §5.2 only: which todo item the request is about.
  String? _targetItemId;

  /// §5.3 only: the suggested names the user has kept.
  final Set<String> _acceptedCategories = {};

  /// The request in flight, cancelled when the dialog closes.
  WebworkAiCompletion? _completion;

  /// The user's decision on the current proposal, while it is awaited.
  Completer<bool>? _decision;

  /// Which run is current: a todo target change starts a new one, and an
  /// older run that ends afterwards must not touch this dialog.
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_app != null) return;
    _app = WebworkAppState.of(context);
    _targetItemId = _defaultTarget();
    unawaited(_run());
  }

  @override
  void dispose() {
    // Closing is the rejection, and a request still streaming is cancelled:
    // nobody is left to see its answer (§2.1).
    _discardCurrent();
    super.dispose();
  }

  void _discardCurrent() {
    final decision = _decision;
    _decision = null;
    if (decision != null && !decision.isCompleted) decision.complete(false);
    final completion = _completion;
    _completion = null;
    completion?.cancel();
  }

  WebworkSection? get _section =>
      _app?.workspace.documents[widget.locator]?.sections[widget.sectionId];

  WebworkTodoList? get _todos {
    final section = _section;
    if (section == null || section.type != WebworkSectionType.todo) return null;
    return const WebworkTodoCodec().listFromSection(section);
  }

  /// The item §5.2 defaults to: the first that is not finished, because "help
  /// complete this task" about a completed task is not a thing a user means.
  String? _defaultTarget() {
    if (widget.action != WebworkAiAction.todoExecution) return null;
    final items = _todos?.items ?? const <WebworkTodo>[];
    if (items.isEmpty) return null;
    return items.firstWhere((t) => !t.isDone, orElse: () => items.first).id;
  }

  WebworkAiRequest _request(
    WebworkAppState app,
    WebworkDocument document,
    WebworkSection section,
  ) {
    final assembled = webworkAssembleAiContext(app, document, section.id);
    var prompt = widget.action.prompt(section);
    if (widget.action == WebworkAiAction.todoExecution) {
      final target = _targetOf(_targetItemId);
      if (target != null) prompt = '$prompt\n\nTask: ${target.title}';
    }
    if (widget.action == WebworkAiAction.categorize) {
      final vocabulary = webworkCategoryVocabulary(app, widget.locator);
      if (vocabulary.isNotEmpty) {
        prompt = '$prompt\n\nExisting categories: ${vocabulary.join(', ')}';
      }
    }
    return WebworkAiRequest(
      task: widget.action.task,
      prompt: prompt,
      context: assembled.text,
      contextMetadata: assembled.metadata,
      drawsOnEncryptedDocument: webworkDrawsOnEncryptedDocument(
        app,
        locator: widget.locator,
        metadata: assembled.metadata,
      ),
      sessionId: app.aiTrail.registry.sessionFor(widget.action.task),
    );
  }

  Future<void> _run() async {
    final app = _app;
    final section = _section;
    final document = app?.workspace.documents[widget.locator];
    if (app == null || section == null || document == null) return;
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;

    final request = _request(app, document, section);

    // The proposal's two callbacks, declared before the run is awaited: each
    // one asks [current] — which checks `mounted` — before it touches state.
    Future<String> propose() {
      final completion = app.ai.start(
        request,
        onText: (text) {
          if (current()) setState(() => _streamed = text);
        },
      );
      _completion = completion;
      return completion.done;
    }

    Future<bool> confirm(String answer) {
      if (!current()) return Future.value(false);
      final decision = Completer<bool>();
      setState(() {
        _completion = null;
        _answer = answer;
        _decision = decision;
        if (widget.action == WebworkAiAction.categorize) {
          _acceptedCategories
            ..clear()
            ..addAll(_parseCategories(answer));
        }
      });
      return decision.future;
    }

    final outcome = await WebworkPreviewThenApply.run<String>(
      atomically: webworkAtomicOver([document]),
      label: widget.action.undoLabel,
      propose: propose,
      confirm: confirm,
      apply: _write,
    );
    if (!mounted || generation != _generation) return;
    switch (outcome.status) {
      case WebworkProposalStatus.accepted:
        _afterApply(app, section);
      case WebworkProposalStatus.rejected:
        return;
      case WebworkProposalStatus.failed:
        final error = outcome.error;
        if (error is WebworkAiRequestCancelled) return;
        setState(() {
          _completion = null;
          _error = app.ai.describeFailure(error ?? 'failed');
        });
    }
  }

  WebworkTodo? _targetOf(String? id) {
    if (id == null) return null;
    for (final todo in _todos?.items ?? const <WebworkTodo>[]) {
      if (todo.id == id) return todo;
    }
    return null;
  }

  /// Splits a suggestion line into plain names.
  ///
  /// The `+`/`-` inheritance operators are stripped rather than rejected: §5.3
  /// says suggestions never invent them, and a model that does anyway has
  /// suggested a *name*, not an inheritance decision — that decision is the
  /// user's to make where they place the category (D2 §3).
  static List<String> _parseCategories(String answer) {
    final out = <String>[];
    for (final raw in answer.split(RegExp(r'[,\n]'))) {
      final name = raw.trim().replaceFirst(RegExp(r'^[+-]'), '').trim();
      if (name.isNotEmpty && !out.contains(name)) out.add(name);
    }
    return out;
  }

  /// §5.5 only: the section an accepted summary was inserted as.
  WebworkSection? _created;

  /// Writes an accepted [answer]. Runs inside the proposal's group, so
  /// whatever it writes is the one undo entry §7 requires.
  ///
  /// Every branch is a §2.3 mutation, and the inverse each returns is
  /// **discarded on purpose**: the document's recorder — the shell's
  /// `WebworkUndoStack` — receives the group, and a second copy kept here would
  /// be the parallel undo bookkeeping seam S8-R exists to prevent.
  void _write(String answer) {
    final section = _section;
    final document = _app?.workspace.documents[widget.locator];
    if (section == null || document == null) return;
    switch (widget.action) {
      case WebworkAiAction.generate:
        webworkApplyGeneratedText(section, answer);
      case WebworkAiAction.todoExecution:
        final target = _targetOf(_targetItemId);
        if (target == null) return;
        const codec = WebworkTodoCodec();
        final list = codec.listFromSection(section);
        for (final todo in list.items) {
          if (todo.id != target.id) continue;
          final existing = todo.description;
          todo.description = existing == null || existing.isEmpty
              ? answer
              : '$existing\n$answer';
        }
        codec.storeListInSection(section, list, label: widget.action.label);
      case WebworkAiAction.categorize:
        webworkWriteCategories(section, [
          ...section.categories,
          for (final name in _acceptedCategories)
            if (!section.categories.contains(name)) name,
        ], label: widget.action.label);
      case WebworkAiAction.summarize:
        _insertSummary(document, section, answer);
      // An agent run is applied by its own dialog and never reaches this one.
      case WebworkAiAction.agent:
        return;
    }
  }

  /// §5.5 — inserts the summary as a **sibling** of the section it describes.
  ///
  /// Sibling rather than child, and the reason is what summarize means: §5.5
  /// summarizes "this section and everything beneath it", so a child would make
  /// the summary part of its own subject and the next summarize would fold the
  /// previous one back in. Immediately *after* is where a reader meets it —
  /// directly following the material it condenses.
  ///
  /// The creation and the body it carries are written inside the proposal's
  /// group, so they reverse together: a half-undone insert would leave an
  /// empty section behind.
  ///
  /// The body is written by [webworkApplyGeneratedText] rather than by building
  /// blocks here, because that function already owns the one encoding of D6's
  /// stored `appflowy-doc/1` shape — a second one here would be the first to
  /// drift.
  void _insertSummary(
    WebworkDocument document,
    WebworkSection section,
    String answer,
  ) {
    final slot = document.slotOf(section.id);
    if (slot == null) return;
    final headline = section.headline.trim();
    final created = document.createSection(
      id: const Uuid().v4(),
      type: WebworkSectionType.text,
      headline: headline.isEmpty ? 'Summary' : 'Summary of $headline',
      parentId: slot.parentId,
      // After the section it describes, not before it.
      index: slot.index + 1,
      label: widget.action.undoLabel,
    );
    webworkApplyGeneratedText(created, answer);
    _created = created;
  }

  /// What the dialog does once an accepted answer is written: close, and for
  /// §5.5 name the section it made.
  ///
  /// An accepted answer that changed nothing — the categories the section
  /// already had, text that was already there — wrote nothing, records no undo
  /// entry and leaves the document clean, all decided inside §2.3.
  void _afterApply(WebworkAppState app, WebworkSection section) {
    final created = _created;
    if (created != null) {
      // woneprpd107: the view stays where it is and a notice names what was
      // made (D4 §6.1). Shown before the pop, while this context still reaches
      // the page's messenger.
      showWebworkCreatedSectionNotice(
        context,
        app,
        section: created,
        message:
            'Created ${webworkQuotedHeadline(created)} after '
            '${webworkQuotedHeadline(section)}.',
      );
    }
    Navigator.of(context).pop();
  }

  /// The user's answer to the current proposal.
  void _decide(bool keep) {
    final decision = _decision;
    _decision = null;
    if (decision != null && !decision.isCompleted) decision.complete(keep);
  }

  /// The slot a §5.5 summary would be inserted beside, or null when there is
  /// none.
  ///
  /// Null for the document root and for a section nothing references — neither
  /// can be given a sibling — and that is what makes the button **absent**
  /// rather than disabled. A control that can never act teaches nothing by
  /// staying visible.
  ({String parentId, int index})? get _summarySlot {
    final section = _section;
    final document = _app?.workspace.documents[widget.locator];
    if (section == null || document == null) return null;
    return document.slotOf(section.id);
  }

  @override
  Widget build(BuildContext context) {
    final answer = _answer;
    final deciding = _decision != null;
    final canApply = widget.action.isApplicable && answer != null && deciding;
    return AlertDialog(
      // Scrolls as a whole where the window is shorter than the dialog —
      // a phone at double text scale (woneqrc7). The answer keeps its own
      // bounded scroll (`_bounded`), which is unaffected: it is bounded.
      scrollable: true,
      title: Text(widget.action.label),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_app case final app?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  webworkAiSessionLine(app.aiTrail.registry,
                      app.aiTrail.registry.sessionFor(widget.action.task)),
                  key: const Key('webwork-ai-session-line'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (widget.action == WebworkAiAction.todoExecution) _targetPicker(),
            if (_error case final error?)
              Text(error, key: const Key('webwork-ai-error'))
            else if (answer == null && _streamed.isEmpty)
              const Center(child: CircularProgressIndicator())
            else if (answer == null)
              // §2.1: the completion as it arrives. Not acceptable yet — the
              // decision is about the whole answer — so no Apply until the
              // stream has ended; Close cancels it.
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  _bounded(
                    Text(_streamed, key: const Key('webwork-ai-streaming')),
                  ),
                ],
              )
            else if (widget.action == WebworkAiAction.categorize)
              _categoryChips(answer)
            else
              _bounded(Text(answer, key: const Key('webwork-ai-result'))),
          ],
        ),
      ),
      actions: [
        if (answer != null)
          TextButton(
            key: const Key('webwork-ai-copy'),
            onPressed: () => Clipboard.setData(ClipboardData(text: answer)),
            child: const Text('Copy'),
          ),
        TextButton(
          key: const Key('webwork-ai-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        // §5.5's own acceptance. Absent — not disabled — when the section has
        // no sibling slot, because that is a permanent property of where the
        // section sits rather than a condition that may clear.
        if (widget.action == WebworkAiAction.summarize &&
            answer != null &&
            deciding &&
            _summarySlot != null)
          FilledButton(
            key: const Key('webwork-ai-insert'),
            onPressed: () => _decide(true),
            child: const Text('Insert as section'),
          ),
        if (canApply)
          FilledButton(
            key: const Key('webwork-ai-apply'),
            onPressed: () => _decide(true),
            child: const Text('Apply'),
          ),
      ],
    );
  }

  /// BOUNDED, and a real model is what showed why. A `SingleChildScrollView`
  /// inside a `mainAxisSize: min` column has no height to scroll within, so it
  /// takes its natural size and the dialog overflows — measured at 916 px past
  /// the surface on a live answer.
  static Widget _bounded(Widget child) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 360),
    child: SingleChildScrollView(child: child),
  );

  Widget _targetPicker() {
    final items = _todos?.items ?? const <WebworkTodo>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return DropdownButton<String>(
      key: const Key('webwork-ai-todo-target'),
      isExpanded: true,
      value: _targetItemId,
      items: [
        for (final todo in items)
          DropdownMenuItem(value: todo.id, child: Text(todo.title)),
      ],
      onChanged: (id) {
        // A new target is a new request: the current one is discarded —
        // cancelled if it is still streaming — before the next starts.
        _discardCurrent();
        setState(() {
          _targetItemId = id;
          _answer = null;
          _streamed = '';
          _error = null;
        });
        unawaited(_run());
      },
    );
  }

  /// The suggestions as toggles rather than a block of text.
  ///
  /// §5.3 returns candidates, not a decision — a list the user cannot edit
  /// before accepting would make "suggestion" a euphemism.
  Widget _categoryChips(String answer) => Wrap(
    key: const Key('webwork-ai-result'),
    spacing: 6,
    children: [
      for (final name in _parseCategories(answer))
        FilterChip(
          key: Key('webwork-ai-category-$name'),
          label: Text(name),
          selected: _acceptedCategories.contains(name),
          onSelected: (on) => setState(() {
            if (on) {
              _acceptedCategories.add(name);
            } else {
              _acceptedCategories.remove(name);
            }
          }),
        ),
    ],
  );
}
