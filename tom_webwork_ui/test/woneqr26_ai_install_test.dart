/// woneqr26 — the D13 §8 notice offers Install when the AI server is not
/// installed, explains it with a link, and installs only when asked.
///
/// The desktop build does not ship Anthropic's Claude Agent SDK; the user
/// installs it from the app. The shell sees that through
/// `WebworkAiServerInstall` — three plain members the composition root binds
/// to the selector — so these tests bind them to a script.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_testkit/fake_ai_run.dart';
import 'package:tom_core_llm/tom_core_llm.dart';

class _Provider extends LlmProvider {
  @override
  String get id => 'provider';

  bool available = false;

  @override
  bool get isAvailable => available;

  @override
  String? get unavailableReason =>
      available ? null : 'the AI server is not installed yet';

  @override
  LlmCapabilities get capabilities => LlmCapabilities(
    canComplete: available,
    canEmbed: false,
    canUseTools: false,
    maxContextTokens: 8000,
  );

  @override
  Stream<LlmEvent> run(LlmRequest request) =>
      fakeAiRun(request, _answer(request));

  Stream<String> _answer(LlmRequest request) => Stream.value('unused');

  @override
  Future<List<double>> embed(String text) async => const [];
}

const _url =
    'https://github.com/al-the-bear/tom_app_webwork/blob/main/'
    'tom_webwork_ai/README.md#installing-the-ai-server';

Widget _host(WebworkAiController ai) => MaterialApp(
  home: Scaffold(body: Center(child: WebworkAiIndicator(controller: ai))),
);

void main() {
  group('woneqr26 the install notice', () {
    late _Provider provider;
    late int runs;
    late Completer<String?> outcome;
    late void Function(String line) progress;

    WebworkAiController controller({bool needed = true}) {
      provider = _Provider();
      runs = 0;
      outcome = Completer<String?>();
      final ai = WebworkAiController(
        provider: provider,
        serverInstall: WebworkAiServerInstall(
          isNeeded: () => needed && !provider.available,
          explanationUrl: _url,
          run: (onProgress) {
            runs++;
            progress = onProgress;
            return outcome.future;
          },
        ),
      );
      addTearDown(ai.dispose);
      return ai;
    }

    testWidgets('WONEQR26-U1: selecting the indicator opens the notice — what '
        'is downloaded, the link, the button — and installs NOTHING yet '
        '[1002]', (tester) async {
      final ai = controller();
      await tester.pumpWidget(_host(ai));
      expect(ai.needsServerInstall, isTrue);

      await tester.tap(find.byKey(const Key('webwork-ai-indicator')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('webwork-ai-install-dialog')), findsOneWidget);
      expect(find.textContaining('proprietary'), findsOneWidget);
      expect(find.textContaining('does not ship it'), findsOneWidget);
      expect(find.text(_url), findsOneWidget);
      expect(find.byKey(const Key('webwork-ai-install-button')), findsOneWidget);
      expect(runs, 0, reason: 'opening the notice must not start a download');
    });

    testWidgets('WONEQR26-U2: Install runs once, shows its progress, and '
        'closes the episode when it succeeds [1002]', (tester) async {
      final ai = controller();
      await tester.pumpWidget(_host(ai));
      await tester.tap(find.byKey(const Key('webwork-ai-indicator')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('webwork-ai-install-button')));
      await tester.pump();
      expect(runs, 1);
      expect(ai.isInstalling, isTrue);
      progress('added 103 packages in 6s');
      await tester.pump();
      expect(find.textContaining('added 103 packages'), findsOneWidget);
      expect(find.text('Installing…'), findsOneWidget);

      // A second press while it runs does not start a second install.
      await tester.tap(find.byKey(const Key('webwork-ai-install-button')));
      await tester.pump();
      expect(runs, 1);

      provider.available = true;
      outcome.complete(null);
      await tester.pumpAndSettle();
      expect(ai.installSucceeded, isTrue);
      expect(find.byKey(const Key('webwork-ai-install-done')), findsOneWidget);
      expect(find.text('Installed. AI is available.'), findsOneWidget);
    });

    testWidgets('WONEQR26-U3: a failed install says why and offers to try '
        'again [1002]', (tester) async {
      final ai = controller();
      await tester.pumpWidget(_host(ai));
      await tester.tap(find.byKey(const Key('webwork-ai-indicator')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('webwork-ai-install-button')));
      await tester.pump();

      outcome.complete('npm ci failed with exit code 1');
      await tester.pumpAndSettle();

      expect(
        find.text('The install failed: npm ci failed with exit code 1'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
      expect(ai.needsServerInstall, isTrue);
    });

    testWidgets('WONEQR26-U4: Install is not offered when the gate is shut for '
        'another reason, or AI is switched off [1002]', (tester) async {
      final other = controller(needed: false);
      expect(other.needsServerInstall, isFalse);
      await tester.pumpWidget(_host(other));
      expect(
        find.byTooltip(
          'the AI server is not installed yet\nThis build cannot retry on '
          'its own.',
        ),
        findsOneWidget,
      );

      final off = controller();
      off.adoptSettings(
        WebworkAiSettings.defaults.copyWith(enabled: false),
      );
      expect(off.needsServerInstall, isFalse);

      final none = WebworkAiController(provider: _Provider());
      addTearDown(none.dispose);
      expect(none.needsServerInstall, isFalse);
    });
  });
}
