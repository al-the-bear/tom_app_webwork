import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_agentic/agent_tools.dart';
import 'package:tom_ai_trail_ui/tom_ai_trail_ui.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:uuid/uuid.dart';
import 'package:tom_llm/tom_llm.dart';
import 'package:tom_todo_model/tom_todo_model.dart';

import '../shell/app_state.dart';
import '../shell/created_section_notice.dart';
import 'agent_run.dart';
import 'ai_controller.dart';
import 'encrypted_runs.dart';
import 'run_dock.dart';
import '../content/section_editor_hosting.dart';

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
  /// The section the button acts on.
  final WebworkSectionTarget target;

  const WebworkAiActionButton({super.key, required this.target});

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    final doc = app.workspace.documentAt(target.documentLocator);
    final section = app.workspace.sectionAt(target);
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
    final available = ai.isAvailableFor(doc, locator: target.documentLocator);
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
          : ai.unavailableReasonFor(doc, locator: target.documentLocator) ??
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
          ? startWebworkAgentRun(
              context,
              locator: target.documentLocator,
              sectionId: section.id,
            )
          : startWebworkAiAction(
              context,
              locator: target.documentLocator,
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

/// Starts [action] over a section in the session that runs AI actions, and
/// docks it in that session's tab of the trail view (D13 §12.5), where its
/// answer streams and is previewed before anything is written (§7).
///
/// Nothing is modal: the shell stays usable, and a second run — an agent
/// run, or an action in another session — can be started beside this one.
/// Refused, with a notice, when the session already has a run (§12.1).
void startWebworkAiAction(
  BuildContext context, {
  required String locator,
  required String sectionId,
  required WebworkAiAction action,
}) {
  final app = WebworkAppState.of(context);
  final run = WebworkAiActionRun(
    app: app,
    locator: locator,
    sectionId: sectionId,
    action: action,
    sessionId: app.aiTrail.registry.sessionFor(action.task.name),
  );
  if (webworkDockAiRun(context, app, run)) run.start();
}

/// Where a docked §5 run is.
enum WebworkAiActionPhase {
  /// Asking the model; the answer streams in.
  working,

  /// The answer is complete and waits for the user's decision.
  deciding,

  /// The answer was kept and written.
  applied,

  /// The request failed; nothing was written.
  failed,
}

/// One §5 action run: D13 §7's [AgentPreviewThenApply] over one request.
///
/// The completion is the proposal: it streams in as it arrives (§2.1), the
/// user decides on the whole of it, and an accepted answer is written inside
/// the run's group, so it is one undo entry. Discarding is the rejection, and
/// it cancels a request still in flight.
class WebworkAiActionRun extends TomDockedAiRun {
  WebworkAiActionRun({
    required this.app,
    required this.locator,
    required this.sectionId,
    required this.action,
    required super.sessionId,
  }) : _targetItemId = null;

  final WebworkAppState app;
  final String locator;
  final String sectionId;
  final WebworkAiAction action;

  WebworkAiActionPhase _phase = WebworkAiActionPhase.working;

  /// Where the run is.
  WebworkAiActionPhase get phase => _phase;

  /// The text received so far, while the completion streams.
  String streamed = '';

  /// The whole answer, once the completion has ended.
  String? answer;

  /// The sentence shown for a failed request — never the error itself.
  String? error;

  String? _targetItemId;

  /// §5.2 only: which todo item the request is about.
  String? get targetItemId => _targetItemId;

  /// §5.3 only: the suggested names the user has kept.
  final Set<String> acceptedCategories = {};

  /// §5.5 only: the section an accepted summary was inserted as.
  WebworkSection? created;

  WebworkAiCompletion? _completion;
  Completer<bool>? _decision;
  Completer<void>? _settled;

  /// Which request is current: a todo target change starts a new one, and an
  /// older one that ends afterwards must not touch this run.
  int _generation = 0;

  @override
  String get title => action.label.replaceAll('…', '');

  @override
  bool get isActive =>
      _phase == WebworkAiActionPhase.working ||
      _phase == WebworkAiActionPhase.deciding;

  @override
  bool get isWorking => _phase == WebworkAiActionPhase.working;

  @override
  bool get needsDecision => _phase == WebworkAiActionPhase.deciding;

  @override
  String get statusLine => switch (_phase) {
    WebworkAiActionPhase.working => '$title: the answer is arriving.',
    WebworkAiActionPhase.deciding =>
      '$title: the answer waits for your decision.',
    WebworkAiActionPhase.applied => '$title: kept.',
    WebworkAiActionPhase.failed => '$title: ${error ?? 'failed'}',
  };

  WebworkSection? get section =>
      app.workspace.documents[locator]?.sections[sectionId];

  WebworkTodoList? get todos {
    final s = section;
    if (s == null || s.type != WebworkSectionType.todo) return null;
    return const WebworkTodoCodec().listFromSection(s);
  }

  /// Starts the request. Called once the run is docked.
  void start() {
    _targetItemId = _defaultTarget();
    unawaited(_run());
  }

  @override
  void discard() {
    final decision = _decision;
    _decision = null;
    if (decision != null && !decision.isCompleted) decision.complete(false);
    final completion = _completion;
    _completion = null;
    completion?.cancel();
  }

  /// The item §5.2 defaults to: the first that is not finished, because "help
  /// complete this task" about a completed task is not a thing a user means.
  String? _defaultTarget() {
    if (action != WebworkAiAction.todoExecution) return null;
    final items = todos?.items ?? const <TomItem>[];
    if (items.isEmpty) return null;
    return items.firstWhere((t) => !t.isDone, orElse: () => items.first).id;
  }

  /// §5.2: a new target is a new request — the current one is discarded,
  /// cancelled if it is still streaming, before the next starts.
  void retargetTodo(String? id) {
    discard();
    _targetItemId = id;
    answer = null;
    streamed = '';
    error = null;
    _phase = WebworkAiActionPhase.working;
    notifyListeners();
    unawaited(_run());
  }

  /// §5.3: keeps or drops one suggested category.
  void toggleCategory(String name, bool keep) {
    if (keep) {
      acceptedCategories.add(name);
    } else {
      acceptedCategories.remove(name);
    }
    notifyListeners();
  }

  /// The user's answer to the proposal. Completes once a kept answer is
  /// written, so a caller can say what was made.
  Future<void> decide(bool keep) async {
    final decision = _decision;
    final settled = _settled;
    _decision = null;
    if (decision == null || decision.isCompleted) return;
    decision.complete(keep);
    await settled?.future;
  }

  LlmRequest _request(WebworkDocument document, WebworkSection section) {
    final assembled = webworkAssembleAiContext(app, document, section.id);
    var prompt = action.prompt(section);
    if (action == WebworkAiAction.todoExecution) {
      final target = _targetOf(_targetItemId);
      if (target != null) prompt = '$prompt\n\nTask: ${target.headline}';
    }
    if (action == WebworkAiAction.categorize) {
      final vocabulary = webworkCategoryVocabulary(app, locator);
      if (vocabulary.isNotEmpty) {
        prompt = '$prompt\n\nExisting categories: ${vocabulary.join(', ')}';
      }
    }
    return webworkAiRequest(
      task: action.task,
      instruction: prompt,
      context: assembled.text,
      contextMetadata: assembled.metadata,
      drawsOnEncryptedDocument: webworkDrawsOnEncryptedDocument(
        app,
        locator: locator,
        metadata: assembled.metadata,
      ),
      sessionId: sessionId,
    );
  }

  Future<void> _run() async {
    final section = this.section;
    final document = app.workspace.documents[locator];
    if (section == null || document == null) return;
    final generation = ++_generation;
    bool current() => !isDisposed && generation == _generation;
    final settled = Completer<void>();
    _settled = settled;

    final request = _request(document, section);

    Future<String> propose() {
      final completion = app.ai.start(
        request,
        onText: (text) {
          if (!current()) return;
          streamed = text;
          notifyListeners();
        },
      );
      _completion = completion;
      return completion.done;
    }

    Future<bool> confirm(String answer) {
      if (!current()) return Future.value(false);
      final decision = Completer<bool>();
      _completion = null;
      this.answer = answer;
      _decision = decision;
      _phase = WebworkAiActionPhase.deciding;
      if (action == WebworkAiAction.categorize) {
        acceptedCategories
          ..clear()
          ..addAll(webworkParseCategories(answer));
      }
      notifyListeners();
      return decision.future;
    }

    final outcome = await AgentPreviewThenApply.run<String>(
      atomically: webworkAtomicOver([document]),
      label: action.undoLabel,
      propose: propose,
      confirm: confirm,
      apply: _write,
    );
    if (!settled.isCompleted) settled.complete();
    if (!current()) return;
    switch (outcome.status) {
      case AgentProposalStatus.accepted:
        _phase = WebworkAiActionPhase.applied;
      case AgentProposalStatus.rejected:
        return;
      case AgentProposalStatus.failed:
        final failure = outcome.error;
        if (failure is WebworkAiRequestCancelled) return;
        _completion = null;
        error = app.ai.describeFailure(failure ?? 'failed');
        _phase = WebworkAiActionPhase.failed;
    }
    notifyListeners();
  }

  TomItem? _targetOf(String? id) {
    if (id == null) return null;
    for (final todo in todos?.items ?? const <TomItem>[]) {
      if (todo.id == id) return todo;
    }
    return null;
  }

  /// Writes an accepted [answer]. Runs inside the proposal's group, so
  /// whatever it writes is the one undo entry §7 requires.
  ///
  /// Every branch is a §2.3 mutation, and the inverse each returns is
  /// **discarded on purpose**: the document's recorder — the shell's
  /// `WebworkUndoStack` — receives the group, and a second copy kept here would
  /// be the parallel undo bookkeeping seam S8-R exists to prevent.
  void _write(String answer) {
    final section = this.section;
    final document = app.workspace.documents[locator];
    if (section == null || document == null) return;
    switch (action) {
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
        codec.storeListInSection(section, list, label: action.label);
      case WebworkAiAction.categorize:
        webworkWriteCategories(section, [
          ...section.categories,
          for (final name in acceptedCategories)
            if (!section.categories.contains(name)) name,
        ], label: action.label);
      case WebworkAiAction.summarize:
        _insertSummary(document, section, answer);
      // An agent run is its own run and never reaches this one.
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
  /// empty section behind. The body is written by [webworkApplyGeneratedText],
  /// which owns the one encoding of D6's stored `appflowy-doc/1` shape.
  void _insertSummary(
    WebworkDocument document,
    WebworkSection section,
    String answer,
  ) {
    final slot = document.slotOf(section.id);
    if (slot == null) return;
    final headline = section.headline.trim();
    final made = document.createSection(
      id: const Uuid().v4(),
      type: WebworkSectionType.text,
      headline: headline.isEmpty ? 'Summary' : 'Summary of $headline',
      parentId: slot.parentId,
      // After the section it describes, not before it.
      index: slot.index + 1,
      label: action.undoLabel,
    );
    webworkApplyGeneratedText(made, answer);
    created = made;
  }

  /// The slot a §5.5 summary would be inserted beside, or null when there is
  /// none — the document root, or a section nothing references. Neither can be
  /// given a sibling, which is what makes the button **absent** rather than
  /// disabled.
  ({String parentId, int index})? get summarySlot {
    final section = this.section;
    final document = app.workspace.documents[locator];
    if (section == null || document == null) return null;
    return document.slotOf(section.id);
  }

  @override
  Widget buildView(BuildContext context) => _AiActionRunView(run: this);

  @override
  Widget buildActions(BuildContext context) =>
      _AiActionRunView(run: this, actions: true);
}

/// Splits a suggestion line into plain names.
///
/// The `+`/`-` inheritance operators are stripped rather than rejected: §5.3
/// says suggestions never invent them, and a model that does anyway has
/// suggested a *name*, not an inheritance decision — that decision is the
/// user's to make where they place the category (D2 §3).
List<String> webworkParseCategories(String answer) {
  final out = <String>[];
  for (final raw in answer.split(RegExp(r'[,\n]'))) {
    final name = raw.trim().replaceFirst(RegExp(r'^[+-]'), '').trim();
    if (name.isNotEmpty && !out.contains(name)) out.add(name);
  }
  return out;
}

/// A §5 run in its session's tab: the session, the streaming answer, then
/// the proposal with Keep and Discard.
class _AiActionRunView extends StatelessWidget {
  final WebworkAiActionRun run;

  /// The button row rather than the body.
  final bool actions;

  const _AiActionRunView({required this.run, this.actions = false});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: run,
    builder: (context, _) => actions ? _buttons(context) : _build(context),
  );

  Widget _buttons(BuildContext context) {
    final answer = run.answer;
    final deciding = run.phase == WebworkAiActionPhase.deciding;
    final canApply = run.action.isApplicable && answer != null && deciding;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 4,
      children: [
        if (answer != null)
          TextButton(
            key: const Key('webwork-ai-copy'),
            onPressed: () => Clipboard.setData(ClipboardData(text: answer)),
            child: const Text('Copy'),
          ),
        TextButton(
          key: const Key('webwork-ai-cancel'),
          onPressed: () => run.app.aiTrail.undock(run.sessionId),
          child: Text(switch (run.phase) {
            WebworkAiActionPhase.working => 'Cancel',
            WebworkAiActionPhase.deciding => 'Discard',
            _ => 'Close',
          }),
        ),
        // §5.5's own acceptance. Absent — not disabled — when the section
        // has no sibling slot, a permanent property of where it sits.
        if (run.action == WebworkAiAction.summarize &&
            answer != null &&
            deciding &&
            run.summarySlot != null)
          FilledButton(
            key: const Key('webwork-ai-insert'),
            onPressed: () => _keep(context),
            child: const Text('Insert as section'),
          ),
        if (canApply)
          FilledButton(
            key: const Key('webwork-ai-apply'),
            onPressed: () => _keep(context),
            child: const Text('Apply'),
          ),
      ],
    );
  }

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final answer = run.answer;
    final registry = run.app.aiTrail.registry;
    return Column(
      key: const Key('webwork-ai-run'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(run.action.label, style: theme.textTheme.titleSmall),
        Text(
          tomAiSessionLine(registry, run.sessionId),
          key: const Key('tom-ai-session-line'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        if (run.action == WebworkAiAction.todoExecution) _targetPicker(),
        if (run.error case final error?)
          Text(error, key: const Key('webwork-ai-error'))
        else if (run.phase == WebworkAiActionPhase.applied)
          Text(
            run.action == WebworkAiAction.summarize
                ? 'Inserted as a section.'
                : 'Kept. Undo reverses it as one step.',
            key: const Key('webwork-ai-applied'),
          )
        else if (answer == null && run.streamed.isEmpty)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (answer == null)
          // §2.1: the completion as it arrives. Not acceptable yet — the
          // decision is about the whole answer — so no Apply until the stream
          // has ended; Cancel stops it.
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(run.streamed, key: const Key('webwork-ai-streaming')),
            ],
          )
        else if (run.action == WebworkAiAction.categorize)
          _categoryChips(answer)
        else
          Text(answer, key: const Key('webwork-ai-result')),
      ],
    );
  }

  /// Keeps the answer; for §5.5 names the section it made (D4 §6.1).
  Future<void> _keep(BuildContext context) async {
    await run.decide(true);
    final created = run.created;
    final section = run.section;
    if (created == null || !context.mounted) return;
    showWebworkCreatedSectionNotice(
      context,
      run.app,
      section: created,
      message: section == null
          ? 'Created ${webworkQuotedHeadline(created)}.'
          : 'Created ${webworkQuotedHeadline(created)} after '
                '${webworkQuotedHeadline(section)}.',
    );
  }

  Widget _targetPicker() {
    final items = run.todos?.items ?? const <TomItem>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return DropdownButton<String>(
      key: const Key('webwork-ai-todo-target'),
      isExpanded: true,
      value: run.targetItemId,
      items: [
        for (final todo in items)
          DropdownMenuItem(value: todo.id, child: Text(todo.headline)),
      ],
      onChanged: run.retargetTodo,
    );
  }

  /// The suggestions as toggles rather than a block of text: §5.3 returns
  /// candidates, not a decision.
  Widget _categoryChips(String answer) => Wrap(
    key: const Key('webwork-ai-result'),
    spacing: 6,
    children: [
      for (final name in webworkParseCategories(answer))
        FilterChip(
          key: Key('webwork-ai-category-$name'),
          label: Text(name),
          selected: run.acceptedCategories.contains(name),
          onSelected: (on) => run.toggleCategory(name, on),
        ),
    ],
  );
}
