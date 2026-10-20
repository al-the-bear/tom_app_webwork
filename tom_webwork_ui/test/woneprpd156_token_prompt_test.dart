/// woneprpd156 — a storage command that needs an access token asks for one.
///
/// Neither root had any way to enter a GitHub token: the backend raised
/// `TomTokenRequiredException`, the shell reported it, and the only
/// advice pointed at a sign-in that did not exist. The shared storage step now
/// asks — for a missing token and for a refused one — keeps the answer through
/// the root's store, and runs the command again.
library;

import 'package:tom_reusable_ui/tom_reusable_ui.dart';
import 'dart:async';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'github:acme/notes/plan.webwork.zip';
const idRoot = 'd1560000-0000-4000-8000-000000000001';

/// A `github:` backend that wants a token and checks it.
class _GatedStorage extends TomStorage {
  _GatedStorage(this.tokens, this.bytes);

  final TomInMemoryTokenSource tokens;
  final Uint8List bytes;
  int reads = 0;

  @override
  bool handles(String l) => l.startsWith('github:');

  Future<void> _authorise(String l) async {
    final token = await tokens.tokenFor('github.com');
    if (token == null) throw const TomTokenRequiredException('github.com');
    if (token.secret != 'good') {
      throw TomTokenRejectedException(l, 'github.com', 'refused');
    }
  }

  @override
  Future<Uint8List> readBytes(String l) async {
    await _authorise(l);
    reads++;
    return bytes;
  }

  @override
  Future<String?> headOf(String l) async {
    await _authorise(l);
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
    WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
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
  List<TomToken> stored,
});

/// Keeps a token in [tokens] and records it, as a root's keeper would.
class _Keeper implements TomTokenKeeper {
  _Keeper(this.tokens, this.stored);

  final TomInMemoryTokenSource tokens;
  final List<TomToken> stored;

  @override
  bool get keepsBeyondSession => true;

  @override
  Future<List<TomTokenListing>> listTokens() async => tokens.listings;

  @override
  Future<bool> storeToken(TomToken token) async {
    tokens.put(token);
    stored.add(token);
    return true;
  }

  @override
  Future<bool> revokeToken(String host) async {
    tokens.remove(host);
    return true;
  }
}

Future<_Rig> _rig(WidgetTester tester, {TomToken? held}) async {
  final tokens = TomInMemoryTokenSource();
  if (held != null) tokens.put(held);
  final stored = <TomToken>[];
  final bytes = (await tester.runAsync(_zip))!;
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [_GatedStorage(tokens, bytes)],
    ),
    keys: keys,
    tokens: _Keeper(tokens, stored),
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
  return (state: state, tokens: tokens, stored: stored);
}

Future<void> _open(WidgetTester tester) async {
  unawaited(runWebworkOpen(
    tester.element(find.byType(WebworkShell)),
    pickLocator: (_) async => locator,
  ));
  await tester.pumpAndSettle();
}

Future<void> _answer(WidgetTester tester, String secret) async {
  await tester.enterText(find.byKey(const Key('tom-token-secret')), secret);
  await tester.tap(find.byKey(const Key('tom-token-confirm')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'WONEPRPD156-T1: no token held — the command asks, keeps the answer, '
    'and opens [1001]',
    (tester) async {
      final r = await _rig(tester);
      await _open(tester);
      expect(find.byKey(const Key('tom-token-prompt')), findsOneWidget);
      expect(
        find.textContaining('Access token for github.com'),
        findsOneWidget,
      );
      await _answer(tester, 'good');
      expect(r.stored.single.secret, 'good');
      expect(r.state.workspace.documents.keys, [locator]);
      expect(find.byKey(const Key('webwork-storage-failure')), findsNothing);
    },
  );

  testWidgets(
    'WONEPRPD156-T2: a refused token says so, and a new one replaces it '
    '[1001]',
    (tester) async {
      final r = await _rig(
        tester,
        held: const TomToken(host: 'github.com', secret: 'expired'),
      );
      await _open(tester);
      expect(find.textContaining('refused the access token'), findsOneWidget);
      await _answer(tester, 'good');
      expect(r.state.workspace.documents.keys, [locator]);
    },
  );

  testWidgets(
    'WONEPRPD156-T3: declining the prompt ends the command quietly [1001]',
    (tester) async {
      final r = await _rig(tester);
      await _open(tester);
      await tester.tap(find.byKey(const Key('tom-token-cancel')));
      await tester.pumpAndSettle();
      expect(r.state.workspace.documents, isEmpty);
      expect(r.stored, isEmpty);
      expect(find.byKey(const Key('webwork-storage-failure')), findsNothing);
    },
  );
}
