/// The D13 §8 install notice: what Install downloads, the link to the full
/// explanation, the button, and the install's progress and outcome
/// (spec_ai_integration §2.3, woneqr26).
///
/// **Why a dialog and not a button on the status line.** Install downloads
/// Anthropic's Claude Agent SDK — proprietary software under Anthropic's terms
/// that Webwork deliberately does not ship — into this app's data folder. That
/// is a decision the user makes knowingly, so the action sits next to the
/// sentence saying what it does and where the details are, and nothing starts
/// until the user presses Install.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ai_controller.dart';

/// Opens the install notice for [controller]'s server install.
///
/// Does nothing when the build has no install action. Returns when the dialog
/// is closed; the install keeps running if the user closes it mid-way, and the
/// status-line indicator still shows that it is.
Future<void> showWebworkAiInstallDialog(
  BuildContext context,
  WebworkAiController controller,
) async {
  if (controller.serverInstall == null) return;
  await showDialog<void>(
    context: context,
    builder: (context) => WebworkAiInstallDialog(controller: controller),
  );
}

/// The install notice itself. Public for tests and for a host that wants to
/// embed it; [showWebworkAiInstallDialog] is the ordinary entry.
class WebworkAiInstallDialog extends StatelessWidget {
  final WebworkAiController controller;

  const WebworkAiInstallDialog({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final install = controller.serverInstall!;
      final installing = controller.isInstalling;
      final failure = controller.installFailure;
      final done = !installing && controller.installSucceeded;
      final theme = Theme.of(context);
      final log = controller.installLog;
      return AlertDialog(
        key: const Key('webwork-ai-install-dialog'),
        title: const Text('Install the AI server'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Webwork's AI runs on Anthropic's Claude Agent SDK. The SDK "
                  "is proprietary software under Anthropic's terms, so "
                  'Webwork does not ship it. Install downloads it with npm '
                  "from the npm registry into this app's data folder — about "
                  '280 MB, once. It needs Node.js 20 or newer, and an '
                  'Anthropic credential to answer prompts.',
                  key: Key('webwork-ai-install-explanation'),
                ),
                const SizedBox(height: 12),
                Text(
                  'What is installed, under which terms, and how to remove it:',
                  style: theme.textTheme.bodySmall,
                ),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        install.explanationUrl,
                        key: const Key('webwork-ai-install-link'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('webwork-ai-install-copy-link'),
                      tooltip: 'Copy the link',
                      icon: const Icon(Icons.copy, size: 16),
                      onPressed: () => Clipboard.setData(
                        ClipboardData(text: install.explanationUrl),
                      ),
                    ),
                  ],
                ),
                if (installing || log.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  if (installing) const LinearProgressIndicator(),
                  const SizedBox(height: 6),
                  Container(
                    key: const Key('webwork-ai-install-log'),
                    constraints: const BoxConstraints(maxHeight: 140),
                    padding: const EdgeInsets.all(6),
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: SingleChildScrollView(
                      reverse: true,
                      child: Text(
                        log.join('\n'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ),
                ],
                if (failure != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    'The install failed: $failure',
                    key: const Key('webwork-ai-install-failure'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (done) ...[
                  const SizedBox(height: 12),
                  Text(
                    controller.isAvailable
                        ? 'Installed. AI is available.'
                        : 'Installed. ${controller.unavailableReason ?? ''}',
                    key: const Key('webwork-ai-install-done'),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(done ? 'Close' : 'Not now'),
          ),
          if (!done)
            FilledButton(
              key: const Key('webwork-ai-install-button'),
              onPressed: installing ? null : controller.installServer,
              child: Text(
                installing
                    ? 'Installing…'
                    : failure != null
                    ? 'Try again'
                    : 'Install',
              ),
            ),
        ],
      );
    },
  );
}
