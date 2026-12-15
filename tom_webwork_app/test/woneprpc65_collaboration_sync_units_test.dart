/// woneprpc65 — the composition root's D28 §9 unit factory for a folder's
/// collaboration container.
///
/// The shell decides *when* a folder joins the loop; this decides *what it
/// joins as*, and it is the root's decision for the S26 reason the store
/// factory is: the encrypted codec is behind `tom_webwork_kdbx.dart`, which
/// `tom_webwork_ui` may not name, and the storage backend set is registered
/// here.
///
/// The property that matters most is the one `woneprpc15` removed the excuse
/// for: **both §4.2 forms join the loop**. A build that registered a unit only
/// for the plaintext sidecar would leave every encrypted folder converging by
/// its store's own compare-and-swap alone — a mechanism the scheduler cannot
/// see, which therefore never *pulls*: a remote annotation would arrive only
/// when this device happened to write.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const folder = '/docs';
const scope = TomAnnotationScope(names: webworkCollaborationNames, folder);
const unreachable = TomAnnotationScope(names: webworkCollaborationNames, 'nowhere:/elsewhere');

/// A backend that answers only the one question the factory asks it.
///
/// `storageFor` is a `handles` scan, and a unit built over the wrong backend
/// fails on its first cycle rather than at composition — so what this fixture
/// has to model is which locators are addressable, and nothing else. Reads and
/// commits throw: a test that reached them would be testing the unit, which
/// `woneprp13` and `woneprpc15` already do.
class _PrefixStorage extends TomStorage {
  final String prefix;

  _PrefixStorage(this.prefix);

  @override
  bool handles(String locator) => locator.startsWith(prefix);

  @override
  Future<String?> headOf(String locator) => throw UnimplementedError();

  @override
  Future<List<TomStorageEntry>> list(String locator) =>
      throw UnimplementedError();

  @override
  Future<TomBundleMedium> readBundle(String locator) =>
      throw UnimplementedError();

  @override
  Future<Uint8List> readBytes(String locator) => throw UnimplementedError();

  @override
  Future<String> commit(
    String locator,
    TomChangeset changeset, {
    String? expectedHead,
    String? message,
    TomCommitProgressSink? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String locator, {String? expectedHead}) =>
      throw UnimplementedError();
}

final class _Store extends TomAnnotationStoreBase {
  _Store(this.scope);

  @override
  final TomAnnotationScope scope;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}
}

WebworkCollaborationSyncUnitFactory factory() => webworkCollaborationSyncUnits(
      documents: WebworkDocumentStore(backends: [_PrefixStorage(folder)]),
      keys: TomKdbxKeyProvider(
        defaultKey: Credentials(ProtectedValue.fromString('woneprpc65')),
      ),
    );

void main() {
  test(
      'WONEPRPC65-10: the plaintext form joins the loop as its own file [0921]',
      () async {
    final store = _Store(scope);
    addTearDown(store.dispose);
    final unit =
        factory()(scope, store, TomCollaborationForm.yaml)!;
    addTearDown(unit.dispose);

    // The file, not the folder: a folder locator would make every document
    // save in it move the sidecar's head.
    expect(unit.locator, '$folder/${webworkCollaborationNames.yaml}');
    expect(store.containerIsSynced, isTrue,
        reason: 'the unit claims the container on construction — one writer');
  });

  test(
      'WONEPRPC65-11: the encrypted form joins it too, which is the whole of '
      'woneprpc15 [0921]', () async {
    final store = _Store(scope);
    addTearDown(store.dispose);
    final unit =
        factory()(scope, store, TomCollaborationForm.kdbx)!;
    addTearDown(unit.dispose);

    expect(unit.locator, '$folder/${webworkCollaborationNames.kdbx}');
    // Derived from the codec's form rather than passed beside it, so the file
    // the unit commits and the file the codec reads cannot disagree — a
    // mismatch fails late and unhelpfully, as a parse error about a file the
    // user believes is fine.
    expect(
      (unit as TomCollaborationSyncUnit).container,
      isA<WebworkKdbxCollaborationContainerCodec>(),
    );
    expect(unit.container.form, TomCollaborationForm.kdbx);
  });

  test(
      'WONEPRPC65-12: a folder no registered backend handles yields no unit '
      '[0921]', () async {
    final store = _Store(unreachable);
    addTearDown(store.dispose);

    // Not a failure: a store can exist over a `TomBundleMedium` the storage port
    // knows nothing about, and a unit over a backend that cannot address the
    // container would fail on its first cycle rather than at composition.
    expect(
      factory()(unreachable, store, TomCollaborationForm.yaml),
      isNull,
    );
    expect(store.containerIsSynced, isFalse);
  });

  test(
      'WONEPRPC65-13: releasing the unit hands the container back to the store '
      '[0921]', () async {
    final store = _Store(scope);
    addTearDown(store.dispose);
    final unit = factory()(scope, store, TomCollaborationForm.yaml)!;
    expect(store.containerIsSynced, isTrue);

    await unit.dispose();
    expect(store.containerIsSynced, isFalse,
        reason: 'the rule is a property of the unit existing, so a discarded '
            'unit must not leave the store unable to write');
  });
}
