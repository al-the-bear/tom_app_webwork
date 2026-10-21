/// woneprpc142 — a container re-keyed by another application.
///
/// Webwork does not re-key a KDBX document itself (D10 §9): changing a
/// document's passphrase is TomPass's or any KeePass-family app's job, at the
/// file level, and Webwork's part is to **respond**. P8 / constraint 7 names two
/// ways a device's key stops opening a file — its own default key changed, or
/// the container was re-keyed elsewhere — and the live suite (WONEPRPB42-L1)
/// grounds only the first. This grounds the second, which the decision makes
/// the only way a Webwork document ever changes key.
///
/// The re-key is done the way a foreign app does it: `package:kdbx` reads the
/// container with the old credentials, replaces them, and writes it back as a
/// new revision. No Webwork code is involved on that side.
library;

import 'package:tom_core_sync/tom_core_sync.dart';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';

import 'package:tom_core_storage/testing.dart';

const locator = 'mem:/vault/handbook.webwork.kdbx';
const idRoot = 'c1420000-0000-4000-8000-000000000001';
const idIntro = 'c1420000-0000-4000-8000-000000000002';

final t0 = DateTime.utc(2026, 9, 29, 9);

Credentials _key(String passphrase) =>
    Credentials(ProtectedValue.fromString(passphrase));

WebworkDocument _doc() {
  final d = WebworkDocument(rootId: idRoot);
  d.attachSection(WebworkSection(
    id: idRoot,
    headline: 'Handbook',
    type: WebworkSectionType.container,
    created: t0,
    modified: t0,
    children: [WebworkChild(ref: WebworkRef(sectionId: idIntro))],
  ));
  d.attachSection(WebworkSection(
    id: idIntro,
    headline: 'Introduction',
    type: WebworkSectionType.text,
    created: t0,
    modified: t0,
    content: {'text': 'before the re-key'},
  ));
  return d;
}

/// What TomPass does when a user changes a file's master key: read with the
/// old credentials, set the new ones, save a new revision.
Future<void> _foreignRekey(
  TomMemoryRemote remote,
  Credentials from,
  Credentials to,
) async {
  final bytes = remote.snapshot(locator)[TomChangeset.containerPath]!;
  final file = await KdbxFormat().read(bytes, from);
  file.credentials = to;
  final rekeyed = await file.save();
  await TomMemoryStorage(remote).commit(
    locator,
    TomChangeset.singleFile(rekeyed),
    expectedHead: remote.headOf(locator),
    message: 'TomPass: change master key',
  );
}

/// Whether [key] opens what the remote currently holds.
Future<bool> _opensWith(TomMemoryRemote remote, Credentials key) async {
  final bytes = remote.snapshot(locator)[TomChangeset.containerPath]!;
  try {
    await KdbxFormat().read(Uint8List.fromList(bytes), key);
    return true;
  } on Exception {
    return false;
  }
}

void main() {
  late TomMemoryRemote remote;
  late TomKdbxKeyProvider keys;
  late WebworkDocumentStore store;
  late WebworkOpenDocument open;
  late TomSyncEngine engine;

  final oldKey = _key('old passphrase');
  final newKey = _key('new passphrase');

  setUp(() async {
    remote = TomMemoryRemote();
    keys = TomKdbxKeyProvider(defaultKey: oldKey);
    store = WebworkDocumentStore(
      backends: [TomMemoryStorage(remote)],
      codecs: [
        const WebworkBundleDocumentCodec(),
        WebworkKdbxDocumentCodec(keys: keys),
      ],
    );
    open = WebworkOpenDocument(locator: locator, document: _doc());
    await store.save(open, now: t0);
    engine = TomSyncEngine(
      unit: WebworkDocumentSyncUnit(store: store, open: open),
      journal: TomMemoryCommitJournal(),
    );
  });

  tearDown(() async {
    await engine.dispose();
    store.close();
  });

  test(
      'WONEPRPC142-1: a container re-keyed elsewhere blocks the next cycle '
      'with "the default key was rejected", and nothing is written [0929]',
      () async {
    final headBefore = open.head;
    await _foreignRekey(remote, oldKey, newKey);
    final commitsBefore = remote.commits.length;

    final status = await engine.syncNow();

    expect(status.lastError, isA<TomKeyRequiredException>());
    expect(status.keyRequiredReason, 'the default key was rejected');
    expect(engine.needsKey, isTrue);
    expect(status.offline, isFalse, reason: 'the bytes arrived; the key failed');
    expect(open.head, headBefore);
    expect(remote.commits.length, commitsBefore,
        reason: 'a device that cannot open the container must not write it');
  });

  test(
      'WONEPRPC142-2: the new key releases the loop, and this device\'s next '
      'save keeps the foreign key rather than restoring its own [0929]',
      () async {
    await _foreignRekey(remote, oldKey, newKey);
    await engine.syncNow();
    expect(engine.needsKey, isTrue);

    // What W11 does once the user types the new passphrase.
    keys.setKeyFor(locator, newKey);
    final released = await engine.keySupplied();
    expect(engine.needsKey, isFalse);
    expect(released.lastError, isNull);
    expect(open.head, remote.headOf(locator));

    // A local edit after the release, published by the loop.
    open.document.updateContent(idIntro, {'text': 'after the re-key'});
    final pushed = await engine.syncNow();
    expect(pushed.state, TomSyncState.clean);

    expect(await _opensWith(remote, newKey), isTrue,
        reason: 'the re-key is the user\'s decision, made in another app');
    expect(await _opensWith(remote, oldKey), isFalse,
        reason: 'a save must never silently re-key the file back to this '
            'device\'s default');
    final reopened = await store.open(locator);
    expect(reopened.document.sections[idIntro]!.content['text'],
        'after the re-key');
  });
}
