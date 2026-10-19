/// D35 §7.4 in the shell: an agent run, previewed before it is kept, docked in
/// its session's tab of the trail view (D13 §12.5).
///
/// Offered only when the provider reports `canUseTools` (§7.3) — absent
/// otherwise, never a control that fails when pressed. The run is core's
/// [WebworkAgentRun]: every call the model makes lands in one group per
/// document, the user sees the result in place while deciding, accepting keeps
/// one undo entry per document written, and rejecting — or any call being
/// refused — is the compound rollback. Nothing is modal: the shell stays
/// usable while it runs, and other sessions' runs proceed beside it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import '../shell/notices.dart';
import 'agent_grant_dialog.dart';
import 'ai_actions.dart';
import 'ai_controller.dart';
import 'encrypted_runs.dart';
import 'run_dock.dart';
import 'trail/docked_run.dart';
import 'trail/session_picker.dart';

/// The binding for one agent request over the documents [app] has open.
///
/// Every open document is offered. Each call asks the D13 §4.2 withholding
/// resolver the prompt is assembled through — extended by `agentTools.enabled`
/// (D35 §10) — whether a document's AI state is on: one it is off for is not
/// listed or searched, and a call naming it is told why rather than told it
/// does not exist. Calls record into a staging log that [WebworkAgentRun]
/// commits to [WebworkAppState.audit] when the run ends.
WebworkAgentToolBinding webworkAgentBindingFor(
  WebworkAppState app,
  WebworkAgentInvocation invocation,
) {
  final documents = [
    for (final entry in app.workspace.documents.entries)
      WebworkAgentDocument(
        locator: entry.key,
        dom: WebworkScopedDom(
          entry.value,
          WebworkLocalDomSink(entry.value, documentLocator: entry.key),
        ),
        document: entry.value,
      ),
  ];
  final withholding = app.ai.agentContextResolver(app.resolver);
  final staging = WebworkMemoryAuditLog();
  final context = app.scripts.isAvailable
      ? WebworkHostedAgentToolContext(
          documents: documents,
          invocation: invocation,
          audit: staging,
          withholding: withholding,
          host: app.scripts.host,
          settings: app.scripts.settings,
          maxResultTokens: app.ai.provider.capabilities.maxContextTokens,
        )
      : WebworkAgentToolContext(
          documents: documents,
          invocation: invocation,
          audit: staging,
          withholding: withholding,
        );
  return WebworkAgentToolBinding(context: context);
}

/// Docks a new agent run over the section [sectionId] of [locator] in the
/// session the agent runs in, asking for its instruction there.
void startWebworkAgentRun(
  BuildContext context, {
  required String locator,
  required String sectionId,
}) {
  final app = WebworkAppState.of(context);
  final run = WebworkDockedAgentRun(
    app: app,
    locator: locator,
    sectionId: sectionId,
    sessionId: app.aiTrail.registry.agentSession,
  );
  webworkDockAiRun(context, app, run);
}

/// Where a docked agent run is.
enum WebworkAgentRunPhase {
  /// Asking the user for the instruction.
  asking,

  /// The model is working; its calls land in the run's groups.
  running,

  /// The result is shown in place and waits for Keep or Discard.
  previewing,

  /// Kept, discarded or rolled back.
  finished,
}

/// One agent run in its session's tab.
class WebworkDockedAgentRun extends WebworkDockedAiRun {
  WebworkDockedAgentRun({
    required this.app,
    required this.locator,
    required this.sectionId,
    required super.sessionId,
  });

  final WebworkAppState app;
  final String locator;
  final String sectionId;

  /// The instruction being written, kept here so switching tabs keeps it.
  final TextEditingController instruction = TextEditingController();

  /// Whether the user asked to let the agent run scripts (§5.2).
  bool allowScripts = false;

  WebworkAgentRunPhase _phase = WebworkAgentRunPhase.asking;

  /// Where the run is.
  WebworkAgentRunPhase get phase => _phase;

  /// The run's outcome while previewing, and once it has ended.
  WebworkAgentRunOutcome? outcome;

  /// What happened, once the run has ended.
  String? result;

  Completer<bool>? _decision;

  /// The model request while the run is asking it, for Cancel.
  WebworkAiCompletion? _completion;

  @override
  String get title => 'Ask the agent';

  @override
  bool get isActive => _phase != WebworkAgentRunPhase.finished;

  @override
  bool get isWorking => _phase == WebworkAgentRunPhase.running;

  @override
  bool get needsDecision => _phase == WebworkAgentRunPhase.previewing;

  @override
  String get statusLine => switch (_phase) {
        WebworkAgentRunPhase.asking => 'Agent: waiting for an instruction.',
        WebworkAgentRunPhase.running => 'Agent: working.',
        WebworkAgentRunPhase.previewing =>
          'Agent: its changes wait for your decision.',
        WebworkAgentRunPhase.finished => 'Agent: ${result ?? 'finished'}',
      };

  void setAllowScripts(bool value) {
    allowScripts = value;
    notifyListeners();
  }

  @override
  void discard() {
    // Not yet accepted: a preview torn down is rejected.
    final decision = _decision;
    _decision = null;
    if (decision != null && !decision.isCompleted) decision.complete(false);
    // A run torn down mid-run is cancelled: the request stops and the run's
    // groups roll back, as for a refused step.
    cancel();
  }

  /// Stops the model request. The run's drive then fails with
  /// [WebworkAiRequestCancelled], so `WebworkAgentRun` rolls its groups back
  /// newest-first — the rollback a refused step gets — and the controller
  /// logs `ai.request.cancelled`, not a failure.
  void cancel() {
    final completion = _completion;
    _completion = null;
    completion?.cancel();
  }

  /// Starts the run with [invocation] — minted plainly, or granted script
  /// execution by the §5.2 dialog the view raised.
  Future<void> start(WebworkAgentInvocation invocation) async {
    final text = instruction.text.trim();
    if (text.isEmpty) return;
    final document = app.workspace.documents[locator];
    final section = document?.sections[sectionId];
    if (document == null || section == null) return;
    final assembled = webworkAssembleAiContext(app, document, section.id);
    _phase = WebworkAgentRunPhase.running;
    notifyListeners();

    // Built before the run is awaited; the run drives it with its binding.
    WebworkAiRequest request(WebworkAgentToolBinding binding) =>
        WebworkAiRequest(
          task: WebworkAiTask.agent,
          prompt: text,
          context: assembled.text,
          contextMetadata: assembled.metadata,
          toolBinding: binding,
          drawsOnEncryptedDocument: webworkDrawsOnEncryptedDocument(
            app,
            locator: locator,
            metadata: assembled.metadata,
            toolScope: true,
          ),
          sessionId: sessionId,
        );

    final ended = await WebworkAgentRun.execute(
      binding: webworkAgentBindingFor(app, invocation),
      audit: app.audit,
      label: 'Agent: ${_short(text)}',
      drive: (binding) {
        // Kept for Cancel, which stops this request.
        final completion = app.ai.start(request(binding));
        _completion = completion;
        return completion.done;
      },
      confirm: (preview) {
        if (isDisposed) return Future.value(false);
        final decision = Completer<bool>();
        _phase = WebworkAgentRunPhase.previewing;
        outcome = preview;
        _decision = decision;
        notifyListeners();
        return decision.future;
      },
    );
    _completion = null;
    if (isDisposed) return;
    _phase = WebworkAgentRunPhase.finished;
    outcome = ended;
    result = _describe(ended);
    notifyListeners();
  }

  String _describe(WebworkAgentRunOutcome outcome) {
    switch (outcome.status) {
      case WebworkAgentRunStatus.accepted:
        return outcome.steps.isEmpty
            ? 'The agent made no changes.'
            : 'Kept. Each document the agent changed has one undo step for '
                  'the whole run.';
      case WebworkAgentRunStatus.rejected:
        return 'Discarded. Nothing the agent did was kept.';
      case WebworkAgentRunStatus.rolledBack:
        final failed = outcome.failedStep;
        if (failed != null) {
          final step = outcome.steps[failed - 1];
          return 'Step $failed (${step.toolName}) was refused: '
              '${step.error!.message} Nothing the agent did was kept.';
        }
        if (outcome.error is WebworkAiRequestCancelled) {
          return 'Cancelled. Nothing the agent did was kept.';
        }
        return '${app.ai.describeFailure(outcome.error ?? 'failed')} '
            'Nothing the agent did was kept.';
    }
  }

  /// The user's answer to the preview.
  void decide(bool keep) {
    final decision = _decision;
    _decision = null;
    if (decision == null || decision.isCompleted) return;
    decision.complete(keep);
    _phase = WebworkAgentRunPhase.running;
    notifyListeners();
  }

  static String _short(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';

  @override
  Widget buildView(BuildContext context) => _AgentRunView(run: this);

  @override
  Widget buildActions(BuildContext context) =>
      _AgentRunView(run: this, actions: true);

  @override
  void dispose() {
    instruction.dispose();
    super.dispose();
  }
}

/// An agent run in its session's tab: the instruction, then the run, then its
/// result in place with Keep and Discard.
class _AgentRunView extends StatelessWidget {
  const _AgentRunView({required this.run, this.actions = false});

  final WebworkDockedAgentRun run;

  /// The button row rather than the body.
  final bool actions;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: run,
        builder: (context, _) => actions
            ? Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: _actions(context),
              )
            : Column(
                key: const Key('webwork-agent-run'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Ask the agent',
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  _body(context),
                ],
              ),
      );

  void _close() => run.app.aiTrail.undock(run.sessionId);

  Future<void> _start(BuildContext context) async {
    if (run.instruction.text.trim().isEmpty) return;
    final app = run.app;
    final WebworkAgentInvocation invocation;
    if (run.allowScripts) {
      // §5.2: consent is a per-invocation act, asked for here, every time.
      final granted = await showWebworkScriptExecutionGrant(context, app.ai);
      if (granted == null || run.isDisposed) return;
      invocation = granted;
    } else {
      invocation = app.ai.mintInvocation();
    }
    await run.start(invocation);
  }

  List<Widget> _actions(BuildContext context) => switch (run.phase) {
        WebworkAgentRunPhase.asking => [
          TextButton(
            key: const Key('webwork-agent-run-cancel'),
            onPressed: _close,
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-agent-run-start'),
            onPressed: () => _start(context),
            child: const Text('Run'),
          ),
        ],
        // §7.4: a run can be stopped while the model works; what it wrote so
        // far is rolled back.
        WebworkAgentRunPhase.running => [
          TextButton(
            key: const Key('webwork-agent-run-stop'),
            onPressed: run.cancel,
            child: const Text('Cancel'),
          ),
        ],
        WebworkAgentRunPhase.previewing => [
          TextButton(
            key: const Key('webwork-agent-run-reject'),
            onPressed: () => run.decide(false),
            child: const Text('Discard'),
          ),
          FilledButton(
            key: const Key('webwork-agent-run-accept'),
            onPressed: () => run.decide(true),
            child: const Text('Keep changes'),
          ),
        ],
        WebworkAgentRunPhase.finished => [
          FilledButton(
            key: const Key('webwork-agent-run-close'),
            onPressed: _close,
            child: const Text('Close'),
          ),
        ],
      };

  /// D35 §7.4 / D31 §3.2: how many calls the dry run would refuse, said
  /// before the user decides.
  static String _dryRunSummary(WebworkAgentRunOutcome outcome) {
    final refused = outcome.dryRun.where((s) => s.error != null).length;
    final unchecked = outcome.dryRun.where((s) => s.notSimulated).length;
    final parts = [
      refused == 0
          ? 'A dry run from where the agent started would refuse none of '
                'these calls.'
          : 'A dry run from where the agent started would refuse '
                '$refused of these calls.',
      if (unchecked > 0)
        '$unchecked ran a script, which a dry run does not do.',
    ];
    return parts.join(' ');
  }

  /// The line under one step: its own refusal, or — while previewing — what
  /// the dry run says about it when that is not plain success.
  Widget? _stepNote(WebworkAgentRunOutcome outcome, WebworkAgentRunStep step) {
    final error = step.error;
    if (error != null) return Text('${error.code.wire}: ${error.message}');
    if (run.phase != WebworkAgentRunPhase.previewing) return null;
    final dry = outcome.dryRunOf(step.index);
    if (dry == null || dry.ok) return null;
    final dryError = dry.error;
    return Text(
      dryError == null
          ? 'Not checked by the dry run: it runs a script.'
          : 'A dry run would refuse this call: ${dryError.code.wire}: '
                '${dryError.message}',
      key: Key('webwork-agent-run-dry-${step.index}'),
    );
  }

  Widget _body(BuildContext context) {
    final app = run.app;
    switch (run.phase) {
      case WebworkAgentRunPhase.asking:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('webwork-agent-run-instruction'),
              controller: run.instruction,
              autofocus: true,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'What should the agent do?',
              ),
            ),
            // D13 §12.8: the session the run is traced in. Choosing another
            // moves this run to that session's tab.
            WebworkAiSessionPicker(
              registry: app.aiTrail.registry,
              agent: true,
              onChanged: (id) {
                try {
                  app.aiTrail.moveDocked(run, id);
                } on WebworkAiSessionException catch (e) {
                  webworkShowNotice(ScaffoldMessenger.maybeOf(context),
                      kind: 'ai-session', message: e.message);
                }
              },
            ),
            if (app.scripts.isAvailable)
              CheckboxListTile(
                key: const Key('webwork-agent-run-allow-scripts'),
                contentPadding: EdgeInsets.zero,
                value: run.allowScripts,
                onChanged: (v) => run.setAllowScripts(v ?? false),
                title: const Text('Let it run scripts for this action'),
                subtitle: const Text(
                  'You will be asked to confirm, with what that allows.',
                ),
              ),
            const SizedBox(height: 8),
            const Text(
              'You will see what it changed before anything is kept.',
            ),
          ],
        );
      case WebworkAgentRunPhase.running:
        return const Padding(
          padding: EdgeInsets.all(12),
          child: Center(child: CircularProgressIndicator()),
        );
      case WebworkAgentRunPhase.previewing:
      case WebworkAgentRunPhase.finished:
        final outcome = run.outcome!;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (run.result case final result?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  result,
                  key: const Key('webwork-agent-run-result'),
                ),
              ),
            if (outcome.answer.isNotEmpty) ...[
              Text(outcome.answer, key: const Key('webwork-agent-run-answer')),
              const SizedBox(height: 8),
            ],
            Text(
              '${outcome.steps.length} tool calls',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if (run.phase == WebworkAgentRunPhase.previewing &&
                outcome.dryRun.isNotEmpty)
              Text(
                _dryRunSummary(outcome),
                key: const Key('webwork-agent-run-dry-summary'),
              ),
            for (final step in outcome.steps)
              ListTile(
                key: Key('webwork-agent-run-step-${step.index}'),
                dense: true,
                leading: Icon(step.ok ? Icons.check : Icons.block),
                title: Text('${step.index}. ${step.toolName}'),
                subtitle: _stepNote(outcome, step),
              ),
          ],
        );
    }
  }
}
