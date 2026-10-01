import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';

import '../controller/workspace_controller.dart';
import '../shell/app_state.dart';
import '../shell/created_section_notice.dart';
import 'agent_run_dialog.dart';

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
      // D35 §7.3: absent, not disabled, for a provider that cannot use tools
      // — no later edit can make it a control that fails when pressed.
      if (app.ai.provider.capabilities.canUseTools) WebworkAiAction.agent,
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

class _AiActionDialogState extends State<_AiActionDialog> {
  WebworkAppState? _app;
  String? _answer;
  /// The sentence shown for a failed request — never the error itself.
  String? _error;

  /// §5.2 only: which todo item the request is about.
  String? _targetItemId;

  /// §5.3 only: the suggested names the user has kept.
  final Set<String> _acceptedCategories = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_app != null) return;
    _app = WebworkAppState.of(context);
    _targetItemId = _defaultTarget();
    unawaited(_run());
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

  Future<void> _run() async {
    final app = _app;
    final section = _section;
    final document = app?.workspace.documents[widget.locator];
    if (app == null || section == null || document == null) return;

    final assembled = WebworkAiContextAssembler().assemble(
      document,
      section.id,
      // D13 §3's context is the section *and its descendants*, which reach
      // across documents like any other subtree. Without this a transcluded
      // chapter simply was not in the prompt.
      resolver: app.workspace.resolver,
      maxContextTokens: app.ai.provider.capabilities.maxContextTokens,
    );
    var prompt = widget.action.prompt(section);
    if (widget.action == WebworkAiAction.todoExecution) {
      final target = _targetOf(_targetItemId);
      prompt = target == null
          ? prompt
          : '$prompt\n\nTask: ${target.title}';
    }
    if (widget.action == WebworkAiAction.categorize) {
      final vocabulary = <String>{
        for (final s in document.sections.values) ...s.categories,
      }..removeWhere((c) => c.startsWith('+') || c.startsWith('-'));
      if (vocabulary.isNotEmpty) {
        prompt = '$prompt\n\nExisting categories: ${vocabulary.join(', ')}';
      }
    }

    try {
      final answer = await app.ai.run(WebworkAiRequest(
        task: widget.action.task,
        prompt: prompt,
        context: assembled.text,
      ));
      if (!mounted) return;
      setState(() {
        _answer = answer;
        if (widget.action == WebworkAiAction.categorize) {
          _acceptedCategories
            ..clear()
            ..addAll(_parseCategories(answer));
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = app.ai.describeFailure(error));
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

  void _apply() {
    final app = _app;
    final section = _section;
    final answer = _answer;
    if (app == null || section == null || answer == null) return;

    // Every branch below is one §2.3 mutation, and the inverse each returns is
    // **discarded on purpose**: the document's recorder — the shell's
    // `WebworkUndoStack` — already holds it, and a second copy kept here would
    // be the parallel undo bookkeeping seam S8-R exists to prevent. Nothing
    // else needs the value either, now that whether the write happened is a
    // question the document answers for itself.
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
        codec.storeListInSection(
          section,
          list,
          label: widget.action.label,
        );
      case WebworkAiAction.categorize:
        webworkWriteCategories(
          section,
          [
            ...section.categories,
            for (final name in _acceptedCategories)
              if (!section.categories.contains(name)) name,
          ],
          label: widget.action.label,
        );
      // An agent run is applied by its own dialog, through the run's group,
      // and never reaches this one.
      case WebworkAiAction.summarize || WebworkAiAction.agent:
        return;
    }

    // An accepted answer that changed nothing — the categories the section
    // already had, text that was already there — writes nothing, records no
    // undo entry and leaves the document clean, all decided inside §2.3.
    Navigator.of(context).pop();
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

  /// §5.5 — inserts the summary as a **sibling** of the section it describes.
  ///
  /// Sibling rather than child, and the reason is what summarize means: §5.5
  /// summarizes "this section and everything beneath it", so a child would make
  /// the summary part of its own subject and the next summarize would fold the
  /// previous one back in. Immediately *after* is where a reader meets it —
  /// directly following the material it condenses.
  ///
  /// One `runGroup`, so the creation and the body it carries reverse together:
  /// a group records as a single mutation, and a half-undone insert would leave
  /// an empty section behind.
  ///
  /// The body is written by [webworkApplyGeneratedText] rather than by building
  /// blocks here, because that function already owns the one encoding of D6's
  /// stored `appflowy-doc/1` shape — a second one here would be the first to
  /// drift.
  void _insertAsSection() {
    final app = _app;
    final section = _section;
    final answer = _answer;
    final document = app?.workspace.documents[widget.locator];
    final slot = _summarySlot;
    if (app == null || section == null || answer == null ||
        document == null || slot == null) {
      return;
    }

    final headline = section.headline.trim();
    late final WebworkSection created;
    document.runGroup('Insert summary', () {
      created = document.createSection(
        id: const Uuid().v4(),
        type: WebworkSectionType.text,
        headline: headline.isEmpty ? 'Summary' : 'Summary of $headline',
        parentId: slot.parentId,
        // After the section it describes, not before it.
        index: slot.index + 1,
        label: 'Insert summary',
      );
      webworkApplyGeneratedText(created, answer);
    });

    // woneprpd107: the view stays where it is and a notice names what was
    // made (D4 §6.1). Shown before the pop, while this context still reaches
    // the page's messenger.
    showWebworkCreatedSectionNotice(
      context,
      app,
      section: created,
      message: 'Created ${webworkQuotedHeadline(created)} after '
          '${webworkQuotedHeadline(section)}.',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final answer = _answer;
    final canApply = widget.action.isApplicable && answer != null;
    return AlertDialog(
      title: Text(widget.action.label),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.action == WebworkAiAction.todoExecution) _targetPicker(),
            if (_error case final error?)
              Text(error, key: const Key('webwork-ai-error'))
            else if (answer == null)
              const Center(child: CircularProgressIndicator())
            else if (widget.action == WebworkAiAction.categorize)
              _categoryChips(answer)
            else
              // BOUNDED, and a real model is what showed why. A
              // `SingleChildScrollView` inside a `mainAxisSize: min` column has
              // no height to scroll within, so it takes its natural size and
              // the dialog overflows — measured at 916 px past the surface on a
              // live answer. The fake provider's canned two-line reply never
              // reached the edge, so this was invisible offline.
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: SingleChildScrollView(
                  child: Text(answer, key: const Key('webwork-ai-result')),
                ),
              ),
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
            _summarySlot != null)
          FilledButton(
            key: const Key('webwork-ai-insert'),
            onPressed: _insertAsSection,
            child: const Text('Insert as section'),
          ),
        if (canApply)
          FilledButton(
            key: const Key('webwork-ai-apply'),
            onPressed: _apply,
            child: const Text('Apply'),
          ),
      ],
    );
  }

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
        setState(() {
          _targetItemId = id;
          _answer = null;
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
