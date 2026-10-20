/// woneqrc5 — the status line's sign-in item (D4 §2.3, D3 §5).
///
/// A root whose credential lives for the session binds a [WebworkSignIn]; the
/// status line then carries "Sign in", which raises the one token dialog
/// outside any open, and afterwards the host the session is signed into with
/// the root's note on how long that lasts. The sign-in is the root's token
/// keeper, so the prompt a storage command raises writes to the same place
/// and the item follows it. A root that binds none has no item.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _locator = 'github:acme/notes/plan.webwork.zip';
const _root = 'c5000000-0000-4000-8000-000000000002';
const _note = 'Kept for this tab only; a reload signs you out.';

/// A `github:` backend that wants a token.
class _GatedStorage extends TomStorage {
  _GatedStorage(this.tokens, this.bytes);

  final TomInMemoryTokenSource tokens;
  final Uint8List bytes;

  @override
  bool handles(String l) => l.startsWith('github:');

  Future<void> _authorise() async {
    if (await tokens.tokenFor('github.com') == null) {
      throw const TomTokenRequiredException('github.com');
    }
  }

  @override
  Future<Uint8List> readBytes(String l) async {
    await _authorise();
    return bytes;
  }

  @override
  Future<String?> headOf(String l) async {
    await _authorise();
    return 'h1';
  }

  @override
  Future<List<TomStorageEntry>> list(String l) async => const [];
  @override
  Future<TomBundleMedium> readBundle(String l) =>
      throw UnimplementedError('single-file only');
  @override
  Future<String> commit(
    String l,
    TomChangeset c, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async => 'h2';
  @override
  Future<void> delete(String l) async {}
}

Future<Uint8List> _zip() async {
  final medium = TomMemoryBundleMedium();
  await const WebworkBundleStore().save(
    WebworkDocument.of(rootId: _root, sections: [
      WebworkSection(
        id: _root,
        headline: 'Plan',
        type: WebworkSectionType.container,
      ),
    ]),
    medium,
  );
  return medium.toZip();
}

typedef _Rig = ({
  WebworkAppState state,
  TomInMemoryTokenSource tokens,
  WebworkSignIn? signIn,
});

Future<_Rig> _rig(
  WidgetTester tester, {
  bool bindSignIn = true,
  TomToken? held,
  Size size = const Size(1400, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final tokens = TomInMemoryTokenSource();
  if (held != null) tokens.put(held);
  final bytes = (await tester.runAsync(_zip))!;
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final signIn = bindSignIn
      ? WebworkSignIn(
          host: 'github.com',
          keeper: WebworkSessionTokenKeeper(tokens),
          sessionNote: _note,
        )
      : null;
  if (signIn != null) addTearDown(signIn.dispose);
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [_GatedStorage(tokens, bytes)],
    ),
    keys: keys,
    signIn: signIn,
  );
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: WebworkAppScope(
        state: state,
        child: const Scaffold(body: SafeArea(child: WebworkShell())),
      ),
    ),
  );
  await tester.pump();
  return (state: state, tokens: tokens, signIn: signIn);
}

Future<void> _answer(WidgetTester tester, String secret, {String? account}) async {
  await tester.enterText(find.byKey(const Key('webwork-token-secret')), secret);
  if (account != null) {
    await tester.enterText(
        find.byKey(const Key('webwork-token-account')), account);
  }
  await tester.tap(find.byKey(const Key('webwork-token-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'WONEQRC5-U1: a root that binds no sign-in has no item, and binding one '
      'binds it as the token keeper too [1006]', (tester) async {
    final none = await _rig(tester, bindSignIn: false);
    expect(find.byKey(const Key('webwork-sign-in')), findsNothing);
    expect(find.byKey(const Key('webwork-signed-in')), findsNothing);
    expect(none.state.tokens, isNull);
  });

  testWidgets(
      'WONEQRC5-U2: "Sign in" raises the token dialog for the host, keeps the '
      'answer in the session source, and shows who is signed in [1006]',
      (tester) async {
    final r = await _rig(tester);
    expect(identical(r.state.tokens, r.signIn), isTrue,
        reason: 'the sign-in is the keeper the prompt and Settings write to');
    expect(find.byKey(const Key('webwork-sign-in')), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byKey(const Key('webwork-signed-in')), findsNothing);

    await tester.tap(find.byKey(const Key('webwork-sign-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-token-prompt')), findsOneWidget);
    // The host is the item's, not asked for: this is the storage prompt's
    // shape, not the Settings area's "Add a token".
    expect(find.text('Access token for github.com'), findsOneWidget);
    expect(find.byKey(const Key('webwork-token-host')), findsNothing);

    await _answer(tester, 'ghp_pasted', account: 'octocat');
    expect(find.byKey(const Key('webwork-token-prompt')), findsNothing);
    expect(r.tokens.listings,
        const [TomTokenListing(host: 'github.com', account: 'octocat')]);
    expect(find.byKey(const Key('webwork-sign-in')), findsNothing);
    expect(find.byKey(const Key('webwork-signed-in')), findsOneWidget);
    expect(find.text('octocat@github.com'), findsOneWidget);
    expect(r.signIn!.signedIn, isNotNull);

    // The popover carries the root's note on how long the credential lasts.
    await tester.tap(find.byKey(const Key('webwork-signed-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-signed-in-popover')), findsOneWidget);
    expect(find.textContaining(_note), findsOneWidget);
    // And nothing on screen is the secret.
    expect(find.textContaining('ghp_pasted'), findsNothing);
  });

  testWidgets(
      'WONEQRC5-U3: cancelling the dialog signs nobody in [1006]',
      (tester) async {
    final r = await _rig(tester);
    await tester.tap(find.byKey(const Key('webwork-sign-in')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-token-cancel')));
    await tester.pumpAndSettle();
    expect(r.tokens.listings, isEmpty);
    expect(find.byKey(const Key('webwork-sign-in')), findsOneWidget);
  });

  testWidgets(
      'WONEQRC5-U4: the prompt a github: open raises writes to the same keeper, '
      'so the item follows it [1006]', (tester) async {
    final r = await _rig(tester);
    unawaited(runWebworkOpen(
      tester.element(find.byType(WebworkShell)),
      pickLocator: (_) async => _locator,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('webwork-token-prompt')), findsOneWidget);
    await _answer(tester, 'ghp_from_open');
    expect(r.state.workspace.documents.keys, [_locator]);
    expect(find.byKey(const Key('webwork-signed-in')), findsOneWidget);
    expect(find.text('github.com'), findsWidgets);
    expect(r.signIn!.signedIn, const TomTokenListing(host: 'github.com'));
  });

  testWidgets(
      'WONEQRC5-U5: "Sign out" forgets the token; the item reads "Sign in" '
      'again and the backend asks again [1006]', (tester) async {
    final r = await _rig(
      tester,
      held: const TomToken(host: 'github.com', secret: 'ghp_held'),
    );
    await tester.pump();
    // A root that starts with a credential starts signed in.
    expect(find.byKey(const Key('webwork-signed-in')), findsOneWidget);
    await tester.tap(find.byKey(const Key('webwork-signed-in')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('webwork-sign-out')));
    await tester.pumpAndSettle();
    expect(r.tokens.listings, isEmpty);
    expect(find.byKey(const Key('webwork-sign-in')), findsOneWidget);
    await expectLater(
      r.state.lifecycle.open(_locator),
      throwsA(isA<TomTokenRequiredException>()),
    );
  });

  testWidgets(
      'WONEQRC5-U6: the phone strip carries the item as an icon [1006]',
      (tester) async {
    final r = await _rig(tester, size: const Size(400, 800));
    expect(find.byType(WebworkPhoneShell), findsOneWidget);
    expect(find.byKey(const Key('webwork-sign-in')), findsOneWidget);
    expect(find.byKey(const Key('webwork-sign-in-label')), findsNothing);
    await tester.tap(find.byKey(const Key('webwork-sign-in')));
    await tester.pumpAndSettle();
    await _answer(tester, 'ghp_phone');
    expect(r.signIn!.signedIn, isNotNull);
    expect(find.byKey(const Key('webwork-signed-in')), findsOneWidget);
    expect(find.byKey(const Key('webwork-signed-in-label')), findsNothing);
  });
}
