/// WONEPRPD60 — a document that could not be opened says why.
///
/// Every refusal used to escape the open command as an unhandled error: the
/// user picked a file, nothing opened, and nothing said so. These cases drive
/// the shell's open and create flows over a backend that refuses in each of
/// the ways a real one does.
library;

import 'dart:async';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_core_settings/tom_core_settings.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const locator = 'stub:notes.webwork';
const idRoot = 'd6000000-0000-4000-8000-000000000001';

/// A backend that answers every read with whatever [next] produces, and
/// counts how often it was asked.
class _StubStorage extends TomStorage {
  Object? Function()? refuse;
  final TomMemoryBundleMedium medium = TomMemoryBundleMedium();
  int reads = 0;

  @override
  bool handles(String locator) => locator.startsWith('stub:');

  @override
  Future<List<TomStorageEntry>> list(String locator) async => const [];

  @override
  Future<Uint8List> readBytes(String locator) async =>
      throw TomContainerNotFoundException(locator);

  @override
  Future<TomBundleMedium> readBundle(String locator) async {
    reads++;
    final error = refuse?.call();
    if (error != null) throw error;
    return medium;
  }

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) async {
    final error = refuse?.call();
    if (error != null) throw error;
    return 'head-1';
  }

  @override
  Future<void> delete(String locator) async {}

  @override
  Future<String?> headOf(String locator) async => 'head-0';
}

typedef Rig = ({
  WebworkAppState state,
  _StubStorage storage,
  TomInMemoryDiagnostics log,
});

Future<Rig> rig(WidgetTester tester) async {
  final storage = _StubStorage();
  await const WebworkBundleStore().save(
    WebworkDocument.of(rootId: idRoot, sections: [
      WebworkSection(
        id: idRoot,
        headline: 'Root',
        type: WebworkSectionType.container,
      ),
    ]),
    storage.medium,
  );
  final keys = WebworkKeyController(
    provider: WebworkKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  final log = TomInMemoryDiagnostics();
  final state = WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(keys: keys, backends: [storage]),
    keys: keys,
    sync: WebworkSyncController.unsynced(),
    diagnostics: log,
  );
  addTearDown(state.dispose);
  await tester.pumpWidget(MaterialApp(
    home: WebworkAppScope(
      state: state,
      child: const Scaffold(body: SafeArea(child: WebworkShell())),
    ),
  ));
  return (state: state, storage: storage, log: log);
}

/// Starts the open command as a host would, with the locator already picked.
Future<void> open(WidgetTester tester, {List<String>? remembered}) async {
  final context = tester.element(find.byType(WebworkShell));
  unawaited(runWebworkOpen(
    context,
    pickLocator: (_) async => locator,
    onOpened: (l) async => remembered?.add(l),
  ));
  await tester.pumpAndSettle();
}

Finder failure() => find.byKey(const Key('webwork-storage-failure'));
Finder retry() => find.byKey(const Key('webwork-storage-failure-retry'));
String why(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const Key('webwork-storage-failure-why')))
    .data!;

Future<void> close(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('webwork-storage-failure-close')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'WONEPRPD60-W1: a successful open reports nothing, shows the document '
      'and tells the host [0930]', (tester) async {
    final r = await rig(tester);
    final remembered = <String>[];
    await open(tester, remembered: remembered);

    expect(failure(), findsNothing);
    expect(r.state.workspace.documents.keys, [locator]);
    expect(remembered, [locator]);
    expect(r.log.events.where((e) => e.operation.startsWith('document.')),
        isEmpty);
  });

  testWidgets(
      'WONEPRPD60-W2: nothing at the locator — said, logged, no retry offered, '
      'no document and nothing registered [0930]', (tester) async {
    final r = await rig(tester);
    r.storage.refuse = () => const TomContainerNotFoundException(locator);
    final remembered = <String>[];
    await open(tester, remembered: remembered);

    expect(failure(), findsOneWidget);
    expect(find.text('The document could not be opened'), findsOneWidget);
    expect(why(tester), contains('There is no document at this location'));
    expect(find.byKey(const Key('webwork-storage-failure-where')),
        findsOneWidget);
    expect(retry(), findsNothing);
    final event =
        r.log.events.singleWhere((e) => e.operation == 'document.open.failed');
    expect(event.fields['error'], 'TomContainerNotFoundException');
    expect(event.fields['locator'], locator);

    await close(tester);
    expect(failure(), findsNothing);
    expect(r.state.workspace.documents, isEmpty);
    expect(remembered, isEmpty);
  });

  testWidgets(
      'WONEPRPD60-W3: rate limited — the wait is said and Try again is '
      'offered; taken once the limit has passed, it opens [0930]',
      (tester) async {
    final r = await rig(tester);
    r.storage.refuse = () => TomRateLimitException(
          locator,
          kind: TomRateLimitKind.values.first,
          resetAt: DateTime.now().add(const Duration(minutes: 3)),
        );
    await open(tester);

    expect(why(tester), contains('It asks to wait about 3 minutes'));
    expect(retry(), findsOneWidget);

    r.storage.refuse = null;
    await tester.tap(retry());
    await tester.pumpAndSettle();
    expect(failure(), findsNothing);
    expect(r.state.workspace.documents.keys, [locator]);
  });

  testWidgets(
      'WONEPRPD60-W4: Try again while the backend still refuses reports '
      'again, and each refusal is logged [0930]', (tester) async {
    final r = await rig(tester);
    r.storage.refuse =
        () => const TomUnreachableException(locator, 'No answer');
    await open(tester);
    await tester.tap(retry());
    await tester.pumpAndSettle();

    expect(failure(), findsOneWidget);
    expect(why(tester), 'No answer');
    expect(
        r.log.events.where((e) => e.operation == 'document.open.failed'),
        hasLength(2));
    await close(tester);
  });

  testWidgets(
      'WONEPRPD60-W5: a Git LFS pointer — the storage layer\'s own sentence, '
      'and no retry, because the same read meets the same pointer [0930]',
      (tester) async {
    final r = await rig(tester);
    final error = TomLfsObjectException(
      locator,
      path: 'assets/big.png',
      pointer: const TomLfsPointer(oid: 'sha256:abc', size: 4194304),
      remedy: 'Fetch it with git lfs and commit it as an ordinary file.',
    );
    r.storage.refuse = () => error;
    await open(tester);

    expect(why(tester), error.message);
    expect(why(tester), contains('4194304-byte object'));
    expect(retry(), findsNothing);
    await close(tester);
  });

  testWidgets(
      'WONEPRPD60-W6: a malformed container — named as one, no retry [0930]',
      (tester) async {
    final r = await rig(tester);
    await r.storage.medium.writeString('webwork.yaml', 'webwork: [not, a, map');
    await open(tester);

    expect(failure(), findsOneWidget);
    expect(why(tester),
        startsWith('The file could not be read as a Webwork document'));
    expect(retry(), findsNothing);
    expect(r.state.workspace.documents, isEmpty);
    await close(tester);
  });

  testWidgets(
      'WONEPRPD60-W6b: a container whose parts disagree — a section file '
      'under another section\'s id — is reported the same way [0930]',
      (tester) async {
    final r = await rig(tester);
    final file = (await r.storage.medium.listFiles())
        .firstWhere((f) => f != 'webwork.yaml' && f.endsWith('.webwork.yaml'));
    final body = await r.storage.medium.readString(file);
    await r.storage.medium.writeString(
      file,
      body.replaceFirst(idRoot, 'd6000000-0000-4000-8000-0000000000ff'),
    );
    await open(tester);

    expect(failure(), findsOneWidget);
    expect(why(tester),
        startsWith('The file could not be read as a Webwork document'));
    expect(why(tester), contains('declares id'));
    expect(retry(), findsNothing);
    await close(tester);
  });

  testWidgets(
      'WONEPRPD60-W11: a container in a newer major format — the refusal '
      'names both versions and the location, no retry, nothing opened [1002]',
      (tester) async {
    final r = await rig(tester);
    final manifest = await r.storage.medium.readString('webwork.yaml');
    await r.storage.medium.writeString(
      'webwork.yaml',
      manifest.replaceFirst(
          RegExp(r'formatVersion: .*'), "formatVersion: '2.0'"),
    );
    await open(tester);

    expect(failure(), findsOneWidget);
    expect(why(tester), contains('format 2.0'));
    expect(why(tester), contains('format 1.0'));
    expect(why(tester), contains(locator));
    expect(retry(), findsNothing);
    expect(r.log.events.last.fields['error'], 'WebworkVersionException');
    expect(r.state.workspace.documents, isEmpty);
    await close(tester);
  });

  testWidgets(
      'WONEPRPD60-W7: a host explanation is what is shown, and the log still '
      'names the failure [0930]', (tester) async {
    final r = await rig(tester);
    r.storage.refuse = () => const TomTokenRequiredException('github.com');
    final context = tester.element(find.byType(WebworkShell));
    unawaited(runWebworkOpen(
      context,
      pickLocator: (_) async => locator,
      explain: (error) => error is TomTokenRequiredException
          ? 'Sign in from the status line.'
          : null,
    ));
    await tester.pumpAndSettle();

    expect(why(tester), 'Sign in from the status line.');
    expect(r.log.events.last.fields['error'], 'TomTokenRequiredException');
    await close(tester);
  });

  testWidgets(
      'WONEPRPD60-W8: a create the backend refuses says so, opens nothing and '
      'registers nothing [0930]', (tester) async {
    final r = await rig(tester);
    r.storage.refuse =
        () => const TomStorageException(locator, 'Read-only location');
    final remembered = <String>[];
    final context = tester.element(find.byType(WebworkShell));
    unawaited(runWebworkCreate(
      context,
      pickLocator: (_, _) async => locator,
      newId: () => idRoot,
      onCreated: (l) async => remembered.add(l),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Notes');
    await tester.tap(find.byKey(const Key('webwork-create-location')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(find.text('The document could not be created'), findsOneWidget);
    expect(why(tester), 'Read-only location');
    expect(r.log.events.last.operation, 'document.create.failed');
    await close(tester);
    expect(r.state.workspace.documents, isEmpty);
    expect(remembered, isEmpty);
  });

  testWidgets(
      'WONEPRPD60-W10: a save the backend refuses says so, and the document '
      'stays unsaved; tried again once it answers, it is saved [0930]',
      (tester) async {
    final r = await rig(tester);
    await open(tester);
    r.state.workspace.documents[locator]!.updateHeadline(idRoot, 'Renamed');
    await tester.pump();
    r.storage.refuse =
        () => const TomUnreachableException(locator, 'No answer');

    await tester.tap(find.byKey(const Key('webwork-action-save')));
    await tester.pumpAndSettle();

    expect(find.text('The document could not be saved'), findsOneWidget);
    expect(why(tester), 'No answer');
    expect(r.log.events.last.operation, 'document.save.failed');
    expect(r.state.workspace.isDirty(locator), isTrue);

    r.storage.refuse = null;
    await tester.tap(retry());
    await tester.pumpAndSettle();
    expect(failure(), findsNothing);
    expect(r.state.workspace.isDirty(locator), isFalse);
  });

  testWidgets(
      'WONEPRPD60-W9: a locator the host did not produce ends the command '
      'without a read [0930]', (tester) async {
    final r = await rig(tester);
    final context = tester.element(find.byType(WebworkShell));
    unawaited(runWebworkOpen(context, pickLocator: (_) async => null));
    await tester.pumpAndSettle();
    expect(failure(), findsNothing);
    expect(r.storage.reads, 0);
  });
}
