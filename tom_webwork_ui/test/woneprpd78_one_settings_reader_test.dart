/// woneprpd78 — the D3 §1.2 `collaboration` group has one reader.
///
/// The §5 backend pin was read from the controller's settings and the §4.2
/// form pin by the root's factory, from an object of its own. A root that
/// bound one and not the other resolved backends from a pin it had and forms
/// from a pin it did not, and nothing failed: a form preference that does not
/// reach the chooser writes a second collaboration file beside the first.
///
/// The controller now hands the factory both.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const folderA = '/ws/a';
const folderB = '/ws/b';

typedef Asked = ({
  String folder,
  WebworkAnnotationBackend backend,
  WebworkCollaborationForm? form,
});

void main() {
  late List<Asked> asked;

  WebworkAnnotationController controllerWith(
    WebworkCollaborationSettings settings,
  ) {
    final controller = WebworkAnnotationController(
      settings: settings,
      createStore: (scope, backend, form) {
        asked.add((folder: scope.folder, backend: backend, form: form));
        return WebworkAnnotationStoreResult(
          WebworkSidecarAnnotationStore(
            scope: scope,
            medium: TomMemoryBundleMedium(),
          ),
        );
      },
    );
    addTearDown(controller.dispose);
    return controller;
  }

  setUp(() => asked = []);

  test(
      'WONEPRPD78-1: the factory is handed the form the settings ask for in '
      'that folder, and none where they ask for none [0930]', () async {
    final controller = controllerWith(WebworkCollaborationSettings(
      forms: {folderA: WebworkCollaborationForm.kdbx},
    ));

    await controller.retain('$folderA/handbook.webwork');
    await controller.retain('$folderB/manual.webwork');

    expect(asked, [
      (
        folder: folderA,
        backend: WebworkAnnotationBackend.sidecar,
        form: WebworkCollaborationForm.kdbx,
      ),
      (
        folder: folderB,
        backend: WebworkAnnotationBackend.sidecar,
        form: null,
      ),
    ]);
  });

  test(
      'WONEPRPD78-2: settings adopted after construction are the ones the '
      'next open is built from, in both halves [0930]', () async {
    // The shape of a root: the controller is built before the settings
    // container has been read, and adopts the group when it has.
    final controller = controllerWith(WebworkCollaborationSettings());
    controller.adoptSettings(WebworkCollaborationSettings(
      forms: {folderA: WebworkCollaborationForm.yaml},
      backends: {folderA: WebworkAnnotationBackend.sidecar},
    ));

    await controller.retain('$folderA/handbook.webwork');

    expect(asked.single.form, WebworkCollaborationForm.yaml);
    expect(asked.single.backend, WebworkAnnotationBackend.sidecar);
  });

  test(
      'WONEPRPD78-3: a form applied from the settings panel reaches a '
      'folder opened afterwards [0930]', () async {
    final controller = controllerWith(WebworkCollaborationSettings());
    await controller.applySettings(
      controller.settings.withForm(folderB, WebworkCollaborationForm.kdbx),
    );

    await controller.retain('$folderB/manual.webwork');

    expect(asked.single.form, WebworkCollaborationForm.kdbx);
  });
}
