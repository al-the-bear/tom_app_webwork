/// D35 §7.4 in the shell: an agent run, previewed before it is kept.
///
/// Offered only when the provider reports `canUseTools` (§7.3) — absent
/// otherwise, never a control that fails when pressed. The run is core's
/// [WebworkAgentRun]: every call the model makes lands in one group per
/// document, the user sees the result in place while deciding, accepting keeps
/// one undo entry per document written, and rejecting — or any call being
/// refused — is the compound rollback.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';

import '../shell/app_state.dart';
import 'agent_grant_dialog.dart';
import 'ai_actions.dart';
import 'ai_controller.dart';
import 'encrypted_runs.dart';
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

/// Opens the agent dialog over the section [sectionId] of [locator].
Future<void> showWebworkAgentRun(
  BuildContext context, {
  required String locator,
  required String sectionId,
}) {
  final state = WebworkAppState.of(context);
  return showDialog<void>(
    context: context,
    // Dismissing is cancelling: a run still asking the model is cancelled and
    // rolled back, and one being previewed is discarded (see `dispose`).
    builder: (_) => WebworkAppScope(
      state: state,
      child: _AgentRunDialog(locator: locator, sectionId: sectionId),
    ),
  );
}

enum _Phase { asking, running, previewing, finished }

class _AgentRunDialog extends StatefulWidget {
  const _AgentRunDialog({required this.locator, required this.sectionId});

  final String locator;
  final String sectionId;

  @override
  State<_AgentRunDialog> createState() => _AgentRunDialogState();
}

class _AgentRunDialogState extends State<_AgentRunDialog> {
  final _instruction = TextEditingController();
  var _allowScripts = false;
  var _phase = _Phase.asking;
  WebworkAgentRunOutcome? _preview;
  Completer<bool>? _decision;
  String? _result;

  /// The model request while the run is asking it, for Cancel.
  WebworkAiCompletion? _completion;

  @override
  void dispose() {
    _instruction.dispose();
    // A dialog torn down mid-preview has not been accepted.
    final decision = _decision;
    if (decision != null && !decision.isCompleted) decision.complete(false);
    // One torn down mid-run is cancelled: the request stops and the run's
    // groups roll back, as for a refused step.
    _cancel();
    super.dispose();
  }

  /// Stops the model request. The run's drive then fails with
  /// [WebworkAiRequestCancelled], so `WebworkAgentRun` rolls its groups back
  /// newest-first — the rollback a refused step gets — and the controller
  /// logs `ai.request.cancelled`, not a failure.
  void _cancel() {
    final completion = _completion;
    _completion = null;
    completion?.cancel();
  }

  Future<void> _start() async {
    final app = WebworkAppState.of(context);
    final instruction = _instruction.text.trim();
    if (instruction.isEmpty) return;
    final WebworkAgentInvocation invocation;
    if (_allowScripts) {
      // §5.2: consent is a per-invocation act, asked for here, every time.
      final granted = await showWebworkScriptExecutionGrant(context, app.ai);
      if (granted == null || !mounted) return;
      invocation = granted;
    } else {
      invocation = app.ai.mintInvocation();
    }
    final document = app.workspace.documents[widget.locator];
    final section = document?.sections[widget.sectionId];
    if (document == null || section == null) return;
    final assembled = webworkAssembleAiContext(app, document, section.id);
    setState(() => _phase = _Phase.running);

    // Built before the run is awaited; the run drives it with its binding.
    WebworkAiRequest request(WebworkAgentToolBinding binding) =>
        WebworkAiRequest(
          task: WebworkAiTask.agent,
          prompt: instruction,
          context: assembled.text,
          contextMetadata: assembled.metadata,
          toolBinding: binding,
          drawsOnEncryptedDocument: webworkDrawsOnEncryptedDocument(
            app,
            locator: widget.locator,
            metadata: assembled.metadata,
            toolScope: true,
          ),
          sessionId: app.aiTrail.registry.agentSession,
        );

    final outcome = await WebworkAgentRun.execute(
      binding: webworkAgentBindingFor(app, invocation),
      audit: app.audit,
      label: 'Agent: ${_short(instruction)}',
      drive: (binding) {
        // Kept for Cancel, which stops this request.
        final completion = app.ai.start(request(binding));
        _completion = completion;
        return completion.done;
      },
      confirm: (preview) {
        final decision = Completer<bool>();
        if (!mounted) return Future.value(false);
        setState(() {
          _phase = _Phase.previewing;
          _preview = preview;
          _decision = decision;
        });
        return decision.future;
      },
    );
    _completion = null;
    if (!mounted) return;
    setState(() {
      _phase = _Phase.finished;
      _preview = outcome;
      _result = _describe(app, outcome);
    });
  }

  String _describe(WebworkAppState app, WebworkAgentRunOutcome outcome) {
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
    if (_phase != _Phase.previewing) return null;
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

  static String _short(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 40)}…';

  void _decide(bool keep) {
    _decision?.complete(keep);
    _decision = null;
    setState(() => _phase = _Phase.running);
  }

  @override
  Widget build(BuildContext context) {
    final app = WebworkAppState.of(context);
    return AlertDialog(
      key: const Key('webwork-agent-run'),
      title: const Text('Ask the agent'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(child: _body(app)),
      ),
      actions: switch (_phase) {
        _Phase.asking => [
          TextButton(
            key: const Key('webwork-agent-run-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('webwork-agent-run-start'),
            onPressed: _start,
            child: const Text('Run'),
          ),
        ],
        // §7.4: a run can be stopped while the model works; what it wrote so
        // far is rolled back.
        _Phase.running => [
          TextButton(
            key: const Key('webwork-agent-run-stop'),
            onPressed: _cancel,
            child: const Text('Cancel'),
          ),
        ],
        _Phase.previewing => [
          TextButton(
            key: const Key('webwork-agent-run-reject'),
            onPressed: () => _decide(false),
            child: const Text('Discard'),
          ),
          FilledButton(
            key: const Key('webwork-agent-run-accept'),
            onPressed: () => _decide(true),
            child: const Text('Keep changes'),
          ),
        ],
        _Phase.finished => [
          FilledButton(
            key: const Key('webwork-agent-run-close'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      },
    );
  }

  Widget _body(WebworkAppState app) {
    switch (_phase) {
      case _Phase.asking:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('webwork-agent-run-instruction'),
              controller: _instruction,
              autofocus: true,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'What should the agent do?',
              ),
            ),
            // D13 §12.8: the session the run is traced in.
            WebworkAiSessionPicker(registry: app.aiTrail.registry, agent: true),
            if (app.scripts.isAvailable)
              CheckboxListTile(
                key: const Key('webwork-agent-run-allow-scripts'),
                contentPadding: EdgeInsets.zero,
                value: _allowScripts,
                onChanged: (v) => setState(() => _allowScripts = v ?? false),
                title: const Text('Let it run scripts for this action'),
                subtitle: const Text(
                  'You will be asked to confirm, with what '
                  'that allows.',
                ),
              ),
            const SizedBox(height: 8),
            const Text(
              'You will see what it changed before anything is '
              'kept.',
            ),
          ],
        );
      case _Phase.running:
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      case _Phase.previewing:
      case _Phase.finished:
        final outcome = _preview!;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_result != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _result!,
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
            if (_phase == _Phase.previewing && outcome.dryRun.isNotEmpty)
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
