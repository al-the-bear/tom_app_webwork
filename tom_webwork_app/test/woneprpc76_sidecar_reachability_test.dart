/// woneprpc76 — the composition root must build the sidecar over a transport
/// that can reach the folder, or refuse (D11 §5).
///
/// `woneprpc76` asked for a live round trip of the §5 migration in **both**
/// directions "through `webworkAnnotationStores` — the composition root, not
/// direct construction". Going through the real factory is what found this,
/// and it is why the instruction was written that way.
///
/// The factory took a single `WebworkStorage`, defaulted to
/// `LocalFileSystemStorage`, and resolved nothing. `LocalFileSystemStorage`
/// answers `handles('github:…') == false` — but nobody asked it. So a GitHub
/// folder switched to the sidecar backend got a `WebworkSidecarAnnotationStore`
/// over `DirectoryBundleMedium(Directory('github:owner/repo/…'))`: a **local
/// directory whose name is the locator**, created relative to the process
/// working directory, with **no warning of any kind**. Measured before the fix:
/// the factory returned a store and an empty warning list.
///
/// What that costs is not a failed read. `beginMigration` copies every
/// annotation into that directory, the §5 pin is then written, and the next
/// launch resolves the folder to it — so the annotations are both misplaced and
/// authoritative. It is reachable from a shipped UI button, because
/// `backendsAvailableTo` correctly offers both backends for a GitHub folder.
///
/// Two rules close it, and the second is the one with a design decision in it:
///
/// 1. **Resolve the backend by locator**, exactly as
///    `WebworkDocumentStore.storageFor` does, and refuse a folder no backend
///    handles. D11 §5 already requires the factory to "build what was chosen
///    and refuse what it cannot"; handing the sidecar a backend that cannot
///    address the folder is neither.
/// 2. **The plaintext form cannot serve a remote folder at all**, and that is
///    structural rather than unfinished: `BundleMedium` is synchronous
///    throughout and `WebworkStorage` is async, so no medium over storage can
///    exist without changing that API. So §4.2's *fallback* yields the
///    encrypted form for a remote folder — one possible form is not a choice —
///    while a plaintext form the user **configured** is **refused**, because
///    §5's rule is that selection never silently substitutes.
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

const _githubDoc =
    'github:al-the-bear/tom_github_api_test/woneprpc76/handbook.webwork.kdbx';
const _localDoc = '/tmp-not-used/woneprpc76/handbook.webwork.kdbx';

/// A backend that claims `github:` locators, so the resolution under test has
/// something to find. It never serves a read — the subject is *which* backend
/// the factory picks, not what it answers.
final class _GitHubShapedStorage extends WebworkStorage {
  @override
  bool handles(String locator) => locator.startsWith('github:');

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async => const [];

  @override
  Future<Uint8List> readBytes(String locator) => throw UnimplementedError();

  @override
  Future<BundleMedium> readBundle(String locator) =>
      throw UnimplementedError();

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

  @override
  Future<String?> headOf(String locator) async => null;
}

/// Settings holding nothing but the §4.2 form map.
///
/// The container is never read — `hydrate` is not called — so it only has to
/// be constructible; the same shape `woneprpc13`'s suite uses.
WebworkAppSettings _settingsWith(WebworkCollaborationSettings collaboration) =>
    WebworkAppSettings(
      WebworkSettingsContainer(
        locator: '/nowhere/\${WebworkSettingsContainer.fileName}',
        storage: const LocalFileSystemStorage(),
        keys: WebworkKeyProvider(),
      ),
    )..collaboration = collaboration;

void main() {
  WebworkAnnotationStoreFactory factoryWith({
    required List<WebworkStorage> backends,
    WebworkAppSettings? settings,
  }) =>
      webworkAnnotationStores(
        keys: WebworkKeyProvider(),
        tokens: InMemoryTokenSource([
          WebworkToken(host: WebworkGitHubStorage.host, secret: 'x'),
        ]),
        settings: () => settings,
        journalMedium: MemoryBundleMedium(),
        storageBackends: backends,
      );

  final scope = WebworkAnnotationScope.forDocument(_githubDoc);

  group('woneprpc76 the sidecar is built where it can reach (D11 §5)', () {
    test(
        'C76-01: a remote folder no longer gets a store over a local directory '
        'named after its locator [0922]', () async {
      // THE DEFECT, stated as the thing that must not happen again. Before the
      // fix this returned a `WebworkSidecarAnnotationStore` and no warnings.
      final result = await factoryWith(
        backends: [const LocalFileSystemStorage(), _GitHubShapedStorage()],
      )(scope, WebworkAnnotationBackend.sidecar);

      expect(result.store, isNot(isA<WebworkSidecarAnnotationStore>()),
          reason: 'the plaintext store addresses a local directory, and this '
              'folder is not one');
      expect(result.container?.form, WebworkCollaborationForm.kdbx,
          reason: 'the only form a remote folder can hold');
    });

    test(
        'C76-02: the encrypted form is built over the backend that HANDLES the '
        'folder, not whichever was passed first [0922]', () async {
      // The positive half of rule 1. A store built over the wrong backend is
      // not a visible error — it reads and writes somewhere else — so the
      // assertion has to be about which backend it holds.
      final github = _GitHubShapedStorage();
      final result = await factoryWith(
        backends: [const LocalFileSystemStorage(), github],
      )(scope, WebworkAnnotationBackend.sidecar);

      final store = result.store as WebworkKdbxAnnotationStore;
      expect(store.storage, same(github),
          reason: 'resolved by `handles`, exactly as '
              'WebworkDocumentStore.storageFor resolves it');
    });

    test(
        'C76-03: a folder no backend can reach is REFUSED, not served by the '
        'one that happened to be passed [0922]', () async {
      await expectLater(
        factoryWith(backends: [const LocalFileSystemStorage()])(
            scope, WebworkAnnotationBackend.sidecar),
        throwsA(isA<WebworkAnnotationBackendUnavailable>().having(
          (e) => e.reason,
          'reason',
          contains('no storage backend'),
        )),
        reason: 'D11 §5: the factory builds what was chosen and refuses what '
            'it cannot',
      );
    });

    test(
        'C76-04: a plaintext form the user CONFIGURED for a remote folder is '
        'refused, not quietly upgraded [0922]', () async {
      // The decision in rule 2. Overriding a stated preference is the same
      // class of surprise as serving a sidecar where Issues were asked for —
      // §5 forbids the silent substitution, not the refusal.
      await expectLater(
        factoryWith(
          backends: [const LocalFileSystemStorage(), _GitHubShapedStorage()],
          settings: _settingsWith(WebworkCollaborationSettings().withForm(
            'github:al-the-bear/tom_github_api_test/woneprpc76',
            WebworkCollaborationForm.yaml,
          )),
        )(scope, WebworkAnnotationBackend.sidecar),
        throwsA(isA<WebworkAnnotationBackendUnavailable>().having(
          (e) => e.reason,
          'reason',
          allOf(contains('synchronous file medium'), contains('local folder')),
        )),
      );
    });

    test(
        'C76-05: a LOCAL folder still gets the plaintext form, so the refusal '
        'is about reachability and not about GitHub [0922]', () async {
      // Anti-regression, and it is the case that keeps rule 2 honest: the rule
      // is "no synchronous medium can address this folder", not "the locator
      // has a scheme we dislike". A fix that refused every sidecar would pass
      // C76-01..04 and break the backend everywhere it works.
      final result = await factoryWith(
        backends: [const LocalFileSystemStorage(), _GitHubShapedStorage()],
      )(
        WebworkAnnotationScope.forDocument(_localDoc),
        WebworkAnnotationBackend.sidecar,
      );
      expect(result.store, isA<WebworkSidecarAnnotationStore>());
      expect(result.container?.form, WebworkCollaborationForm.yaml);
    });
  });
}
