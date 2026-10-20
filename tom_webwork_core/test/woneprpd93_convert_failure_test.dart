/// woneprpd93 — the conversion's mid-failure paths, driven through the real
/// converter over a real folder, with the failure injected at the storage
/// layer rather than by constructing an exception.
///
/// The panel tells an operator "the collaboration file was left as it was,
/// and the folder is still open on it". The converter writes the target,
/// then removes the source; nothing asserted what a removal that failed
/// left behind — and it left **both** files, which §4.1 resolves to the
/// encrypted one, so the sentence was false in both halves. A failed
/// removal now takes the target back out.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_testkit/workspace_roots.dart';
import 'support/annotation_ids.dart';

const idIntro = 'd9300000-0000-4000-8000-000000000001';

/// The real filesystem backend, with one operation made to fail per locator.
final class _FailingStorage extends TomStorage {
  final TomStorage inner = const TomLocalFileSystemStorage();
  final Set<String> deleteFails = {};
  final Set<String> commitFails = {};

  @override
  bool handles(String locator) => inner.handles(locator);

  @override
  Future<List<TomStorageEntry>> list(String locator) => inner.list(locator);

  @override
  Future<Uint8List> readBytes(String locator) => inner.readBytes(locator);

  @override
  Future<TomBundleMedium> readBundle(String locator) => inner.readBundle(locator);

  @override
  Future<String> commit(String locator, TomChangeset changeset,
      {String? expectedHead, String? message, TomCommitProgressSink? onProgress}) {
    if (commitFails.contains(locator)) {
      throw TomStorageException(locator, 'disk is full');
    }
    return inner.commit(locator, changeset,
        expectedHead: expectedHead, message: message, onProgress: onProgress);
  }

  @override
  Future<void> delete(String locator) {
    if (deleteFails.contains(locator)) {
      throw TomStorageException(locator, 'could not remove $locator');
    }
    return inner.delete(locator);
  }

  @override
  Future<String?> headOf(String locator) => inner.headOf(locator);
}

void main() {
  late Directory dir;
  late String folder;
  late _FailingStorage storage;
  late TomKdbxKeyProvider keys;
  const codec = WebworkCollaborationCodec();

  WebworkAnnotationScope scope() => WebworkAnnotationScope(folder);
  String yamlPath() => '$folder/${WebworkCollaborationFiles.yaml}';
  String kdbxPath() => '$folder/${WebworkCollaborationFiles.kdbx}';

  setUp(() {
    dir = Directory('${workspaceZtmp().path}/woneprpd93')
      ..createSync(recursive: true);
    folder = dir.createTempSync('folder-').path;
    storage = _FailingStorage();
    keys = TomKdbxKeyProvider()
      ..setKeyFor(
        WebworkCollaborationForm.kdbx.locatorIn(folder),
        Credentials(ProtectedValue.fromString('pw')),
      );
    File(yamlPath()).writeAsStringSync(codec.encode(WebworkCollaboration(
      sections: {
        idIntro: WebworkSectionAnnotations(comments: [
          WebworkComment(
            id: cid('c1'),
            created: DateTime.utc(2026, 9, 30),
            author: 'ada',
            body: 'keep me',
          ),
        ]),
      },
    )));
  });

  tearDown(() {
    if (Directory(folder).existsSync()) Directory(folder).deleteSync(recursive: true);
  });

  Future<WebworkCollaborationForm> convert() => webworkConvertCollaborationContainer(
        storage: storage,
        scope: scope(),
        target: WebworkCollaborationForm.kdbx,
        keys: keys,
      );

  test('D93-01: a conversion that completes removes the source — the half no '
      'double ever exercised [0930]', () async {
    expect(await convert(), WebworkCollaborationForm.kdbx);
    expect(File(kdbxPath()).existsSync(), isTrue);
    expect(File(yamlPath()).existsSync(), isFalse,
        reason: 'the source is removed, not merely superseded');
    final found = await webworkDiscoverCollaboration(storage: storage, scope: scope());
    expect(found.form, WebworkCollaborationForm.kdbx);
    expect(found.bothPresent, isFalse);
  });

  test('D93-02: a target that cannot be written leaves the source alone and '
      'nothing beside it [0930]', () async {
    storage.commitFails.add(WebworkCollaborationForm.kdbx.locatorIn(folder));
    await expectLater(convert(), throwsA(isA<TomStorageException>()));
    expect(File(yamlPath()).existsSync(), isTrue);
    expect(File(kdbxPath()).existsSync(), isFalse);
    final found = await webworkDiscoverCollaboration(storage: storage, scope: scope());
    expect(found.form, WebworkCollaborationForm.yaml);
  });

  test('D93-03: a source that cannot be removed after the target was written '
      'takes the target back out, so the folder is as it was [0930]', () async {
    // The measured case: without the rollback both files remained and §4.1
    // handed the folder to the encrypted one — "left as it was" false twice.
    storage.deleteFails.add(WebworkCollaborationForm.yaml.locatorIn(folder));
    await expectLater(convert(), throwsA(isA<TomStorageException>()));
    expect(File(yamlPath()).existsSync(), isTrue, reason: 'the source stays');
    expect(File(kdbxPath()).existsSync(), isFalse,
        reason: 'the target it had written is discarded');
    final found = await webworkDiscoverCollaboration(storage: storage, scope: scope());
    expect(found.form, WebworkCollaborationForm.yaml);
    expect(found.bothPresent, isFalse);
    expect(codec.decode(File(yamlPath()).readAsStringSync())
        .sections[idIntro]!.comments, hasLength(1));
  });

  test('D93-04: when the discard fails too, both files survive and discovery '
      'names it — the re-open\'s warning, not a silent switch [0930]', () async {
    storage.deleteFails
      ..add(WebworkCollaborationForm.yaml.locatorIn(folder))
      ..add(WebworkCollaborationForm.kdbx.locatorIn(folder));
    await expectLater(convert(), throwsA(isA<TomStorageException>()));
    expect(File(yamlPath()).existsSync(), isTrue);
    expect(File(kdbxPath()).existsSync(), isTrue);
    final found = await webworkDiscoverCollaboration(storage: storage, scope: scope());
    expect(found.bothPresent, isTrue, reason: 'what §4.1 reports on re-open');
  });
}
