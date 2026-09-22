/// woneprpc13 — the composition root's annotation-store factory, driven by
/// D11 §4.1 discovery.
///
/// The property under test is that **one call decides everything**: the caller
/// hands over a scope and the backend §5 already chose, and gets back the store
/// that folder's contents call for — plus whatever §4.1 has to report about
/// them. Nothing else in the product may look at a collaboration file to work
/// out which form it takes, because a second reader is a second answer.
///
/// Four folders exercise the §4.1/§4.2 ladder (plaintext / encrypted / both /
/// empty), and the GitHub branch supplies the "or none" case: a backend the
/// root cannot build is a refusal with a reason, never a silent substitution.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_webwork_app/src/annotation_stores.dart';
import 'package:tom_webwork_app/src/app_settings.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_github.dart';
import 'package:tom_webwork_core/tom_webwork_io.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _folder = '/docs';
const _scope = WebworkAnnotationScope(_folder);

/// A storage backend that exists only as a set of paths.
///
/// Discovery asks two questions — "is there a file at this path" and "what is
/// in this folder" — and both are answerable from a list of names. Reading and
/// committing are not part of the decision, so they throw rather than being
/// half-implemented: a test that reached them would be testing something else.
class _PathStorage extends WebworkStorage {
  final Set<String> paths;

  _PathStorage(Iterable<String> paths) : paths = paths.toSet();

  @override
  bool handles(String locator) => true;

  @override
  Future<String?> headOf(String locator) async =>
      paths.contains(locator) ? 'head-of-$locator' : null;

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async {
    final prefix = locator.endsWith('/') ? locator : '$locator/';
    return [
      for (final path in paths)
        if (path.startsWith(prefix))
          WebworkStorageEntry(
            name: path.substring(prefix.length),
            path: path,
            kind: WebworkEntryKind.file,
          ),
    ];
  }

  @override
  Future<Uint8List> readBytes(String locator) => throw UnimplementedError();

  @override
  Future<BundleMedium> readBundle(String locator) => throw UnimplementedError();

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
    WebworkCommitProgressSink? onProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String locator) => throw UnimplementedError();
}

WebworkKeyProvider _keys() => WebworkKeyProvider(
      defaultKey: Credentials(ProtectedValue.fromString('open sesame')),
    );

/// Settings carrying nothing but a `collaboration` group.
///
/// The container is never read — [WebworkAppSettings.hydrate] is not called —
/// so the locator only has to be a string. What matters is the group, which is
/// what the factory consults.
WebworkAppSettings _settingsWith(WebworkCollaborationSettings collaboration) =>
    WebworkAppSettings(
      WebworkSettingsContainer(
        locator: '/nowhere/${WebworkSettingsContainer.fileName}',
        storage: const LocalFileSystemStorage(),
        keys: _keys(),
      ),
    )..collaboration = collaboration;

/// One call into the composition root's factory, for [backend] over a folder
/// whose contents are exactly [paths].
Future<WebworkAnnotationStoreResult> build({
  Iterable<String> paths = const [],
  WebworkAnnotationBackend backend = WebworkAnnotationBackend.sidecar,
  WebworkAnnotationScope scope = _scope,
  WebworkAppSettings? settings,
  Iterable<WebworkToken> tokens = const [],
}) {
  final factory = webworkAnnotationStores(
    keys: _keys(),
    tokens: InMemoryTokenSource(tokens),
    settings: () => settings,
    storageBackends: [_PathStorage(paths)],
    journalMedium: MemoryBundleMedium(),
  );
  return Future.value(factory(scope, backend));
}

void main() {
  group('woneprpc13 §4.1 discovery decides the sidecar form, in ONE call', () {
    test('WONEPRPC13-1: a folder holding the plaintext file gets the '
        'plaintext store', () async {
      final built = await build(paths: const [
        '$_folder/${WebworkCollaborationFiles.yaml}',
      ]);
      expect(built.store, isA<WebworkSidecarAnnotationStore>());
      expect(built.warnings, isEmpty);
    });

    test('WONEPRPC13-2: a folder holding the encrypted file gets the '
        'encrypted store', () async {
      final built = await build(paths: const [
        '$_folder/${WebworkCollaborationFiles.kdbx}',
      ]);
      expect(built.store, isA<WebworkKdbxAnnotationStore>());
      expect(built.warnings, isEmpty);
    });

    test('WONEPRPC13-3: a folder holding BOTH uses the encrypted one and '
        'says so', () async {
      final built = await build(paths: const [
        '$_folder/${WebworkCollaborationFiles.kdbx}',
        '$_folder/${WebworkCollaborationFiles.yaml}',
      ]);
      expect(built.store, isA<WebworkKdbxAnnotationStore>());
      expect(built.warnings, hasLength(1),
          reason: 'the §4.1 both-present diagnostic must reach the caller');
      // A finding, not a string (woneprpc14): the sentence names both files so
      // a person can act, and the payload says which one lost so a caller can
      // branch without matching on prose.
      expect(built.warnings.single.message,
          contains(WebworkCollaborationFiles.yaml));
      expect(built.warnings.single.message,
          contains(WebworkCollaborationFiles.kdbx));
      expect(built.warnings.single.fields['using'], 'kdbx');
    });

    test('WONEPRPC13-4: an empty folder gets the §4.2 default', () async {
      final built = await build();
      expect(built.store, isA<WebworkSidecarAnnotationStore>());
      expect(built.warnings, isEmpty);
    });

    test('WONEPRPC13-5: an empty folder holding a KDBX DOCUMENT defaults to '
        'the encrypted form', () async {
      final built = await build(paths: const [
        '$_folder/handbook.webwork.kdbx',
      ]);
      expect(built.store, isA<WebworkKdbxAnnotationStore>());
    });
  });

  group('woneprpc13 the settings pin is a preference, not an override', () {
    test('WONEPRPC13-6: it decides for a folder that holds neither file',
        () async {
      final built = await build(
        paths: const ['$_folder/handbook.webwork.kdbx'],
        settings: _settingsWith(WebworkCollaborationSettings()
            .withForm(_folder, WebworkCollaborationForm.yaml)),
      );
      expect(built.store, isA<WebworkSidecarAnnotationStore>(),
          reason: 'the configured form outranks the §4.2 KDBX-document rule');
    });

    test('WONEPRPC13-7: and never displaces a file that already exists',
        () async {
      final built = await build(
        paths: const ['$_folder/${WebworkCollaborationFiles.kdbx}'],
        settings: _settingsWith(WebworkCollaborationSettings()
            .withForm(_folder, WebworkCollaborationForm.yaml)),
      );
      expect(built.store, isA<WebworkKdbxAnnotationStore>(),
          reason: 'editing a setting must not split a folder across two files');
    });
  });

  group('woneprpc13 the GitHub branch builds or refuses — never substitutes',
      () {
    const githubScope = WebworkAnnotationScope('github:al-the-bear/docs');

    test('WONEPRPC13-8: with a token it builds the issue store', () async {
      final built = await build(
        scope: githubScope,
        backend: WebworkAnnotationBackend.githubIssues,
        tokens: [
          const WebworkToken(host: WebworkGitHubStorage.host, secret: 'ghp_x'),
        ],
      );
      expect(built.store, isA<WebworkGitHubIssueAnnotationStore>());
      built.store.dispose();
    });

    test('WONEPRPC13-9: without one it refuses, naming the reason', () async {
      await expectLater(
        build(
          scope: githubScope,
          backend: WebworkAnnotationBackend.githubIssues,
        ),
        throwsA(isA<WebworkAnnotationBackendUnavailable>().having(
          (e) => e.reason,
          'reason',
          contains('token'),
        )),
      );
    });

    test('WONEPRPC13-10: a github locator naming no repository refuses too',
        () async {
      await expectLater(
        build(
          scope: const WebworkAnnotationScope('github:al-the-bear'),
          backend: WebworkAnnotationBackend.githubIssues,
          tokens: [
            const WebworkToken(host: WebworkGitHubStorage.host, secret: 'ghp_x'),
          ],
        ),
        throwsA(isA<WebworkAnnotationBackendUnavailable>()),
      );
    });
  });
}
