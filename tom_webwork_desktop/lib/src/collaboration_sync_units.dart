/// The D28 §9 sync-unit factory for a folder's collaboration container,
/// kept free of `dart:io` so every root that keeps a collaboration file binds
/// the same one: the desktop roots and the browser root (kpass2).
library;

import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_core/tom_webwork_kdbx.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

/// The D28 §9 sync unit for a folder's collaboration container (woneprpc65).
///
/// A composition-root decision for the same S26 reason the store factory above
/// is. Two of the three things a unit needs are this root's to answer and
/// nobody else's: the **encrypted codec** lives behind `tom_webwork_kdbx.dart`,
/// which `tom_webwork_ui` may not name, and the **storage backend set** is
/// registered here. The third, the store, the shell already holds.
///
/// The codec is chosen from the form the D11 store factory *already* decided,
/// never re-derived: §4.1 discovery has one answer, and a second reader of the
/// folder would be a second answer. `WebworkCollaborationSyncUnit` then derives
/// its own locator from the codec's form, so the file the unit commits and the
/// file the codec reads cannot disagree.
///
/// Returns null for a folder no registered backend handles. That is not a
/// failure: a store can exist over a `TomBundleMedium` the storage port knows
/// nothing about, and a unit over a backend that cannot address the container
/// would fail on its first cycle rather than at composition.
WebworkCollaborationSyncUnitFactory webworkCollaborationSyncUnits({
  required WebworkDocumentStore documents,
  required TomKdbxKeyProvider keys,
}) =>
    (scope, store, form) {
      // Only a store that carries the dirty set and the change stream can be a
      // unit — those are what the loop reads. Every backend in this build is
      // one; the type test is what keeps that a fact rather than an assumption.
      if (store is! WebworkAnnotationStoreBase) return null;
      final WebworkCollaborationContainerCodec codec = switch (form) {
        WebworkCollaborationForm.yaml =>
          const WebworkYamlCollaborationContainerCodec(),
        WebworkCollaborationForm.kdbx =>
          WebworkKdbxCollaborationContainerCodec.forFolder(
            keys: keys,
            folder: scope.folder,
          ),
      };
      final TomStorage storage;
      try {
        storage = documents.storageFor(form.locatorIn(scope.folder));
      } on TomStorageException {
        return null;
      }
      return WebworkCollaborationSyncUnit(
        annotations: store,
        storage: storage,
        folder: scope.folder,
        container: codec,
      );
    };
