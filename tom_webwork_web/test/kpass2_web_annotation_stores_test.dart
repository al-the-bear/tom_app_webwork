/// kpass2 — the browser root's D11 store factory builds the encrypted
/// collaboration sidecar in the folder's repository, through the same storage
/// backends the documents go through, and refuses the plaintext form, which
/// needs a folder on a file system.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/testing.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';
import 'package:tom_webwork_web/src/annotation_stores.dart';

void main() {
  const scope = TomAnnotationScope(names: webworkCollaborationNames, 'mem:/notes');

  WebworkAnnotationStoreFactory factory() => webworkWebAnnotationStores(
        keys: TomKdbxKeyProvider(),
        tokens: TomInMemoryTokenSource(),
        journalMedium: TomMemoryBundleMedium(),
        storageBackends: [TomMemoryStorage(TomMemoryRemote())],
      );

  test(
    'KPASS2-A1: a folder that states no form gets the encrypted sidecar '
    '[1113]',
    () async {
      final result =
          await factory()(scope, TomAnnotationBackend.sidecar, null);
      expect(result.store, isA<WebworkKdbxAnnotationStore>());
      expect(result.container?.form, TomCollaborationForm.kdbx);
    },
  );

  test('KPASS2-A2: the plaintext form is refused, with the reason [1113]',
      () async {
    await expectLater(
      factory()(
        scope,
        TomAnnotationBackend.sidecar,
        TomCollaborationForm.yaml,
      ),
      throwsA(
        isA<TomAnnotationBackendUnavailable>().having(
          (e) => e.reason,
          'reason',
          contains('file system'),
        ),
      ),
    );
  });

  test('KPASS2-A3: a folder no backend reaches is refused [1113]', () async {
    await expectLater(
      factory()(
        const TomAnnotationScope(names: webworkCollaborationNames, 'nowhere:/x'),
        TomAnnotationBackend.sidecar,
        null,
      ),
      throwsA(isA<TomAnnotationBackendUnavailable>()),
    );
  });
}
