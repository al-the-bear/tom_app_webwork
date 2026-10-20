/// woneqrc3 — the D10 §5 countdown chip: "a countdown chip in the status line
/// shows the pending auto-clear" of a copied protected value (D3 §6).
///
/// Driven by the shell's one protected clipboard, so the chip reports the
/// service's fact — armed with the delay the copy was armed with — and never
/// the value. The fallback body's password text is pinned here too: a build
/// that reaches it is one that cannot open encrypted documents, and the
/// notice says so.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_crypto/protected_value.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'c3.webwork';
const idRoot = 'c3c00000-0000-4000-8000-000000000001';
const idLogin = 'c3c00000-0000-4000-8000-000000000002';
const secret = 'hunter2-correct-horse-c3c';

class FakeClipboard implements TomClipboardPort {
  String? text;

  @override
  Future<TomClipboardReceipt?> placeConcealed(String value) async {
    text = value;
    return TomClipboardReceipt(value);
  }

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async {
    if (text != receipt.text) return false;
    text = null;
    return true;
  }
}

WebworkDocument doc() => WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
        children: const [WebworkChild(ref: WebworkRef(sectionId: idLogin))],
      ),
      WebworkSection(
        id: idLogin,
        headline: 'Bank',
        type: WebworkSectionType.password,
        content: {
          'username': 'ada',
          'password': TomProtectedValue.of(secret),
        },
      ),
    ]);

WebworkAppState buildState(FakeClipboard port) {
  final keys = WebworkKeyController(
    provider: TomMemoryKeyRegistry(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
    clipboardPort: port,
  );
}

Widget host(WebworkAppState state) => MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    );

void main() {
  testWidgets('WONEQRC3-C1: a protected copy shows the chip counting down, '
      'and the chip goes when the clear runs [1006]', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final port = FakeClipboard();
    final state = buildState(port);
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()));
    state.workspace.openSection(locator: locator, sectionId: idLogin);
    await tester.pump();

    expect(find.byKey(const Key('webwork-status-clipboard-clear')),
        findsNothing);

    await state.protectedClipboard.copy(secret);
    await tester.pump();
    expect(port.text, secret);
    expect(find.byKey(const Key('webwork-status-clipboard-clear')),
        findsOneWidget);
    expect(find.text('Clipboard clears in 30 s'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Clipboard clears in 29 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 28));
    expect(find.text('Clipboard clears in 1 s'), findsOneWidget);
    // Never the value.
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      expect(text.data ?? '', isNot(contains(secret)));
    }

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(port.text, isNull, reason: 'the service cleared the clipboard');
    expect(find.byKey(const Key('webwork-status-clipboard-clear')),
        findsNothing);
  });

  testWidgets('WONEQRC3-C2: a second copy restarts the countdown; clearNow '
      'removes the chip [1006]', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final port = FakeClipboard();
    final state = buildState(port);
    addTearDown(state.dispose);
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()));
    state.workspace.openSection(locator: locator, sectionId: idLogin);
    await tester.pump();

    await state.protectedClipboard.copy('one');
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Clipboard clears in 20 s'), findsOneWidget);
    await state.protectedClipboard.copy('two');
    await tester.pump();
    expect(find.text('Clipboard clears in 30 s'), findsOneWidget);

    await state.protectedClipboard.clearNow();
    await tester.pump();
    expect(find.byKey(const Key('webwork-status-clipboard-clear')),
        findsNothing);
    // Nothing pending once the chip is gone.
    await tester.pump(const Duration(seconds: 31));
  });

  testWidgets('WONEQRC3-C3: the fallback for a password section says the '
      'build cannot open encrypted documents, and shows no field [1006]',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = buildState(FakeClipboard());
    addTearDown(state.dispose);
    // No body registered for `password`: the shell's fallback draws the tab.
    await tester.pumpWidget(host(state));
    state.workspace.openDocument(
        WebworkOpenDocument(locator: locator, document: doc()));
    state.workspace.openSection(locator: locator, sectionId: idLogin);
    await tester.pump();

    expect(find.byType(WebworkFallbackSectionBody), findsOneWidget);
    expect(find.text('This build cannot open encrypted documents.'),
        findsOneWidget);
    expect(find.textContaining('No editor registered'), findsNothing);
    expect(find.text('ada'), findsNothing);
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      expect(text.data ?? '', isNot(contains(secret)));
    }
    for (final text
        in tester.widgetList<SelectableText>(find.byType(SelectableText))) {
      expect(text.data ?? '', isNot(contains(secret)));
      expect(text.data ?? '', isNot(contains('ada')));
    }
  });
}
