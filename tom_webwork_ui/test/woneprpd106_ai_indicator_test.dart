/// woneprpd106 — why AI is unavailable is on the status line, not behind a
/// hover over a greyed-out button.
///
/// The reason existed (woneprpc85) and was reachable only by hovering the
/// disabled action, or long-pressing it on a phone — and the ordinary way to
/// meet the condition is to notice AI is missing, which involves neither. The
/// indicator sits beside the sync and annotation ones, shows the reason
/// itself, is absent while AI is available, and retries when selected.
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

  _Provider({required this.available, this.reason});
  bool available;
  String? reason;

  @override
  bool get isAvailable => available;

  @override
  String? get unavailableReason => available ? null : reason;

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

const _reason = 'No VS Code CLI server on 127.0.0.1:19900–19909 is answering.';

Widget _host(WebworkAiController ai) => MaterialApp(
  home: Scaffold(
    body: Center(child: WebworkAiIndicator(controller: ai)),
  ),
);

void main() {
  group('woneprpd106 the AI status-line indicator', () {
    testWidgets('D106-01: absent — not empty — while AI is available [0930]', (
      tester,
    ) async {
      final ai = WebworkAiController(provider: _Provider(available: true));
      addTearDown(ai.dispose);
      await tester.pumpWidget(_host(ai));
      expect(find.byKey(const Key('webwork-ai-indicator')), findsNothing);
      expect(ai.statusReason, isNull);
    });

    testWidgets('D106-02: when the gate is shut the REASON is on screen, with '
        'no hover [0930]', (tester) async {
      final ai = WebworkAiController(
        provider: _Provider(available: false, reason: _reason),
      );
      addTearDown(ai.dispose);
      await tester.pumpWidget(_host(ai));
      expect(find.byKey(const Key('webwork-ai-indicator')), findsOneWidget);
      // The sentence itself, in a Text — nothing was hovered or pressed.
      expect(find.textContaining('No VS Code CLI server'), findsOneWidget);
    });

    testWidgets('D106-03: selecting it retries, and it says so while it does '
        '[0930]', (tester) async {
      final provider = _Provider(available: false, reason: _reason);
      var calls = 0;
      late void Function() finish;
      final ai = WebworkAiController(
        provider: provider,
        retryAvailability: () {
          calls++;
          // Held open until the test releases it, so "trying" is observable.
          final gate = Completer<bool>();
          finish = () {
            provider.available = true;
            gate.complete(true);
          };
          return gate.future;
        },
      );
      addTearDown(ai.dispose);
      await tester.pumpWidget(_host(ai));

      await tester.tap(find.byKey(const Key('webwork-ai-indicator')));
      await tester.pump();
      expect(calls, 1);
      expect(find.text('AI: trying again…'), findsOneWidget);

      // A second tap while one is in flight does not start another probe.
      await tester.tap(find.byKey(const Key('webwork-ai-indicator')));
      await tester.pump();
      expect(calls, 1);

      finish();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('webwork-ai-indicator')),
        findsNothing,
        reason: 'the retry found a transport, so the indicator goes',
      );
    });

    testWidgets('D106-04: a build with no retry shows the reason and offers '
        'no action [0930]', (tester) async {
      final ai = WebworkAiController(
        provider: _Provider(available: false, reason: _reason),
      );
      addTearDown(ai.dispose);
      await tester.pumpWidget(_host(ai));
      final ink = tester.widget<InkWell>(
        find.byKey(const Key('webwork-ai-indicator')),
      );
      expect(ink.onTap, isNull);
      final tip = tester.widget<Tooltip>(
        find.ancestor(
          of: find.byKey(const Key('webwork-ai-indicator')),
          matching: find.byType(Tooltip),
        ),
      );
      expect(tip.message, contains('cannot retry'));
    });

    testWidgets('D106-05: silent when the user switched AI off, and in a '
        'build with no provider [0930]', (tester) async {
      final off = WebworkAiController(
        provider: _Provider(available: false, reason: _reason),
        settings: const WebworkAiSettings(enabled: false),
      );
      addTearDown(off.dispose);
      await tester.pumpWidget(_host(off));
      expect(
        find.byKey(const Key('webwork-ai-indicator')),
        findsNothing,
        reason: 'the user chose it; the settings section already says so',
      );

      final unconfigured = WebworkAiController();
      addTearDown(unconfigured.dispose);
      await tester.pumpWidget(_host(unconfigured));
      expect(
        find.byKey(const Key('webwork-ai-indicator')),
        findsNothing,
        reason:
            'a build with no provider (the browser root) is a build '
            'decision, and D13 §8 says "not configured" accuses nothing',
      );
    });
  });
}
