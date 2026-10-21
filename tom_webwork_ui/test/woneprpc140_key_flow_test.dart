/// woneprpc140 — the lifecycle producer of "this file will not open".
///
/// `key_prompt.dart` has two producers of a P8 key prompt that must behave
/// identically: a sync cycle, which can only raise a flag
/// (`resolveWebworkKeyBlocks`, covered by WONEPRPB41), and a lifecycle
/// command, which the user is waiting on — `withWebworkKeyFlow`, reached here
/// through the shell's own save flow. What only the second has is the
/// **retry**: it prompts and then runs the action again, in a loop, so it is
/// the one place a *wrong* passphrase produces a second prompt rather than a
/// failed cycle.
///
/// The fixture is the real thing rather than a storage that throws on cue: a
/// `.webwork.kdbx` container written under one passphrase to the in-memory
/// remote, re-saved by a device that holds no key. The KDBX codec itself then
/// says "no key configured" and, after a wrong passphrase, "the per-file key
/// was rejected" — the two refusals the loop exists to answer — so a pass
/// here means the flow answers what the codec actually raises.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
// The key controller is built over the kdbx-side `TomKdbxKeyProvider`.
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

import 'package:tom_core_storage/testing.dart';

const locator = 'mem:/vault/handbook.webwork.kdbx';
const idRoot = 'c1400000-0000-4000-8000-000000000001';
const right = 'correct horse';

WebworkDocument _doc() {
  final d = WebworkDocument.of(rootId: idRoot, sections: [
    WebworkSection(
      id: idRoot,
      headline: 'Handbook',
      type: WebworkSectionType.container,
    ),
  ]);
  return d;
}

/// A device's key controller and lifecycle, wired as a desktop root wires
/// them: the KDBX provider behind the port, and the KDBX codec registered over
/// that same provider. The shell registers no codec of its own.
({WebworkKeyController keys, WebworkLifecycleController lifecycle}) _wiring(
  TomMemoryRemote remote,
) {
  final provider = TomKdbxKeyProvider();
  final keys = WebworkKeyController(
    provider: provider,
    store: TomInMemoryKeyStore(),
  );
  return (
    keys: keys,
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: [TomMemoryStorage(remote)],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: provider),
      ],
    ),
  );
}

/// The vault on the remote, written under [right], and the open document that
/// write left behind — its head and base are the container's, so a later save
/// of it is an ordinary save rather than a merge against an unknown ancestor.
Future<({TomMemoryRemote remote, WebworkOpenDocument open})> _existingVault() async {
  final remote = TomMemoryRemote();
  final wiring = _wiring(remote);
  await wiring.keys.registerOverride(
    locator,
    const TomKeyMaterial(passphrase: right),
  );
  final open = WebworkOpenDocument(locator: locator, document: _doc());
  await wiring.lifecycle.save(open);
  return (remote: remote, open: open);
}

/// The device that opened the vault and has since lost its key — a restart
/// after an unremembered passphrase — with one unsaved edit.
({WebworkAppState app, WebworkOpenDocument open}) _device(
  ({TomMemoryRemote remote, WebworkOpenDocument open}) vault,
) {
  final remote = vault.remote;
  final wiring = _wiring(remote);
  final app = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: wiring.lifecycle,
    keys: wiring.keys,
  );
  final open = vault.open;
  app.workspace.openDocument(open);
  app.workspace.openSection(locator: locator, sectionId: idRoot);
  open.document.updateHeadline(idRoot, 'Handbook, revised');
  return (app: app, open: open);
}

/// Hosts a Save button that runs the shell's save flow and keeps its result.
class _SaveHost extends StatefulWidget {
  const _SaveHost();

  @override
  State<_SaveHost> createState() => _SaveHostState();
}

class _SaveHostState extends State<_SaveHost> {
  bool finished = false;
  WebworkSaveResult? result;

  @override
  Widget build(BuildContext context) => Center(
        child: FilledButton(
          key: const Key('c140-save'),
          onPressed: () async {
            final r = await runWebworkSave(context);
            setState(() {
              finished = true;
              result = r;
            });
          },
          child: const Text('Save'),
        ),
      );
}

Widget _host(WebworkAppState app) => MaterialApp(
      home: WebworkAppScope(
        state: app,
        child: const Scaffold(body: _SaveHost()),
      ),
    );

_SaveHostState _hostState(WidgetTester tester) =>
    tester.state<_SaveHostState>(find.byType(_SaveHost));

/// Lets the real KDBX work (key derivation, encryption) finish, then settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Finder get _prompt => find.byKey(const Key('tom-key-passphrase'));

Future<void> _answer(WidgetTester tester, String passphrase) async {
  await tester.enterText(_prompt, passphrase);
  await tester.tap(find.byKey(const Key('tom-key-confirm')));
  await _settle(tester);
}

void main() {
  late ({TomMemoryRemote remote, WebworkOpenDocument open}) vault;
  late TomMemoryRemote remote;

  setUp(() async {
    vault = await _existingVault();
    remote = vault.remote;
  });

  testWidgets(
      'WONEPRPC140-1: a save that needs a key prompts once and succeeds on '
      'the retry [0929]', (tester) async {
    final d = _device(vault);
    await tester.pumpWidget(_host(d.app));
    final commitsBefore = remote.commits.length;

    await tester.tap(find.byKey(const Key('c140-save')));
    await _settle(tester);
    expect(_prompt, findsOneWidget,
        reason: 'the codec refused for want of a key, so the flow asks');
    expect(find.textContaining('no key configured'), findsOneWidget);

    await _answer(tester, right);

    expect(_prompt, findsNothing);
    expect(_hostState(tester).finished, isTrue);
    expect(_hostState(tester).result, isNotNull);
    expect(remote.commits.length, commitsBefore + 1);
    expect(d.open.document.dirty, isFalse);
  });

  testWidgets(
      'WONEPRPC140-2: a rejected key prompts a second time, and the right '
      'one saves [0929]', (tester) async {
    final d = _device(vault);
    await tester.pumpWidget(_host(d.app));
    final commitsBefore = remote.commits.length;

    await tester.tap(find.byKey(const Key('c140-save')));
    await _settle(tester);
    await _answer(tester, 'wrong horse');

    // The action ran again, the codec rejected the key, and the loop asked
    // again — a failed save here would be the single-attempt shape.
    expect(_prompt, findsOneWidget);
    expect(find.textContaining('rejected'), findsOneWidget);
    expect(_hostState(tester).finished, isFalse);
    expect(remote.commits.length, commitsBefore);

    await _answer(tester, right);

    expect(_hostState(tester).result, isNotNull);
    expect(remote.commits.length, commitsBefore + 1);
    expect(d.open.document.dirty, isFalse);
  });

  testWidgets(
      'WONEPRPC140-3: a cancelled prompt stops the save and leaves the '
      'document dirty [0929]', (tester) async {
    final d = _device(vault);
    await tester.pumpWidget(_host(d.app));
    final commitsBefore = remote.commits.length;

    await tester.tap(find.byKey(const Key('c140-save')));
    await _settle(tester);
    await tester.tap(find.text('Cancel'));
    await _settle(tester);

    expect(_prompt, findsNothing, reason: 'no second prompt: cancel is a '
        'decision, and the loop must stop rather than spin');
    expect(_hostState(tester).finished, isTrue);
    expect(_hostState(tester).result, isNull);
    expect(remote.commits.length, commitsBefore);
    expect(d.open.document.dirty, isTrue,
        reason: 'nothing was saved, so nothing may be marked saved');
  });

  testWidgets(
      'WONEPRPC140-4: an action that fails after its host is gone returns '
      'null and raises no prompt [0929]', (tester) async {
    final d = _device(vault);
    late BuildContext captured;
    await tester.pumpWidget(MaterialApp(
      home: WebworkAppScope(
        state: d.app,
        child: Builder(builder: (context) {
          captured = context;
          return const SizedBox();
        }),
      ),
    ));
    // The host goes away while the action is still to come.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(captured.mounted, isFalse);

    var attempts = 0;
    final result = await withWebworkKeyFlow<String>(captured, locator, () async {
      attempts++;
      throw TomKeyRequiredException(locator, 'no key configured');
    });
    await tester.pumpAndSettle();

    expect(result, isNull);
    expect(attempts, 1);
    expect(_prompt, findsNothing);
  });
}
