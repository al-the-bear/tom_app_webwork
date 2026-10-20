/// woneprpc14 — D11 §4.2's "explicit folder action", as the controller
/// performs it.
///
/// §4.2 fixes a folder's container form at creation and allows exactly one way
/// out: an explicit act. The act is awkward for a reason that is not incidental
/// — the live store holds the very file the conversion deletes — so the
/// controller has to tear its own store down, convert, and put a store back.
/// Every test here is about one of the three moments that sequence can go
/// wrong:
///
///  * **before** — an unflushed write is in memory and the converter reads
///    storage, so a conversion that did not flush would drop it silently;
///  * **during** — the folder has no store at all, and a converter that throws
///    would leave it that way;
///  * **instead** — the states where the action must refuse rather than guess.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/diagnostics.dart';
import 'package:tom_webwork_core/tom_webwork_core.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

const _folder = '/docs';
const _scope = WebworkAnnotationScope(_folder);
const _locator = '$_folder/handbook.webwork.kdbx';

final class _Store extends WebworkAnnotationStoreBase {
  _Store(this.scope, this.form);

  @override
  final WebworkAnnotationScope scope;

  /// Which container this store stands for, so a test can tell the store built
  /// before a conversion from the one built after it.
  final WebworkCollaborationForm form;

  int flushes = 0;
  int disposals = 0;
  Object? flushError;

  @override
  Future<void> loadAll() async {}

  @override
  Future<void> persist(Set<String> sections) async {}

  @override
  Future<void> retireSource() async {}

  @override
  Future<void> flush() async {
    flushes++;
    final failure = flushError;
    if (failure != null) throw failure;
    await super.flush();
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await super.dispose();
  }
}

/// A folder whose container form the test controls, and which records every
/// conversion asked of it.
class _Folder {
  _Folder({this.form = WebworkCollaborationForm.yaml, this.bothPresent = false});

  WebworkCollaborationForm form;
  bool bothPresent;
  Object? convertError;

  final List<WebworkCollaborationForm> requested = [];
  final List<_Store> built = [];

  WebworkAnnotationStoreResult store(
    WebworkAnnotationScope scope,
    WebworkAnnotationBackend backend,
    WebworkCollaborationForm? configured,
  ) {
    if (backend == WebworkAnnotationBackend.githubIssues) {
      // The Issues backend keeps no collaboration file, so it carries no
      // container — which is what makes the conversion action absent for it
      // rather than merely disabled.
      final store = _Store(scope, WebworkCollaborationForm.yaml);
      built.add(store);
      return WebworkAnnotationStoreResult(store);
    }
    final store = _Store(scope, form);
    built.add(store);
    return WebworkAnnotationStoreResult(
      store,
      container: WebworkCollaborationChoice(
        form: form,
        discovery: WebworkCollaborationDiscovery(
          scope: scope,
          present: bothPresent
              ? WebworkCollaborationForm.values.toSet()
              : {form},
        ),
      ),
    );
  }

  Future<WebworkCollaborationForm> convert(
    WebworkAnnotationScope scope,
    WebworkCollaborationForm target,
  ) async {
    requested.add(target);
    final failure = convertError;
    if (failure != null) throw failure;
    form = target;
    return target;
  }
}

WebworkAnnotationController _controller(
  _Folder folder, {
  bool withConverter = true,
  TomDiagnostics? diagnostics,
}) =>
    WebworkAnnotationController(
      settings: WebworkCollaborationSettings(),
      diagnostics: diagnostics ?? const TomNullDiagnostics(),
      createStore: folder.store,
      convertContainer: withConverter ? folder.convert : null,
    );

void main() {
  group('woneprpc14 the conversion, when it runs', () {
    test('WONEPRPC14-11: flushes, replaces the store, and keeps the holders '
        '[0918]', () async {
      final folder = _Folder();
      final controller = _controller(folder);
      await controller.retain(_locator);
      await controller.retain('$_folder/second.webwork.zip');
      final before = folder.built.single;

      final change = await controller.convertCollaborationForm(
        scope: _scope,
        target: WebworkCollaborationForm.kdbx,
      );

      expect(change.from, WebworkCollaborationForm.yaml);
      expect(change.to, WebworkCollaborationForm.kdbx);
      expect(folder.requested, [WebworkCollaborationForm.kdbx]);

      // Before: anything only in memory would have been dropped by a converter
      // that reads the file.
      expect(before.flushes, 1);
      expect(before.disposals, 1, reason: 'nothing may hold the deleted file');

      // After: a live store in the new form, and the two documents that were
      // holding the folder still are.
      expect(controller.collaborationFormOf(_scope),
          WebworkCollaborationForm.kdbx);
      expect(folder.built.last.form, WebworkCollaborationForm.kdbx);
      await controller.release(_locator);
      expect(controller.storeFor('$_folder/second.webwork.zip'), isNotNull,
          reason: 'a conversion must not silently drop a holder');
      controller.dispose();
    });

    test('WONEPRPC14-12: records what it did [0918]', () async {
      final sink = TomInMemoryDiagnostics();
      final folder = _Folder();
      final controller = _controller(folder, diagnostics: sink);
      await controller.retain(_locator);
      await controller.convertCollaborationForm(
        scope: _scope,
        target: WebworkCollaborationForm.kdbx,
      );

      final logged = sink.events
          .where((event) => event.operation == 'collaboration.convert')
          .toList();
      expect(logged, hasLength(1));
      expect(logged.single.fields,
          containsPair('from', 'yaml'));
      expect(logged.single.fields, containsPair('to', 'kdbx'));
      expect(logged.single.fields, containsPair('folder', _folder));
      controller.dispose();
    });
  });

  group('woneprpc14 the conversion, when it does not', () {
    test('WONEPRPC14-13: a folder holding BOTH files is refused, and the '
        'converter is never called [0918]', () async {
      final folder = _Folder(bothPresent: true);
      final controller = _controller(folder);
      await controller.retain(_locator);

      expect(controller.collaborationBothPresent(_scope), isTrue);
      await expectLater(
        controller.convertCollaborationForm(
          scope: _scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains(WebworkCollaborationFiles.kdbx),
              contains(WebworkCollaborationFiles.yaml)),
        )),
      );
      // The point of refusing *here* as well as in the converter: nothing was
      // torn down, so the folder is exactly as it was.
      expect(folder.requested, isEmpty);
      expect(folder.built.single.disposals, 0);
      expect(controller.storeFor(_locator), isNotNull);
      controller.dispose();
    });

    test('WONEPRPC14-14: a converter that throws leaves the folder with a '
        'LIVE store [0918]', () async {
      final folder = _Folder()..convertError = StateError('disk is full');
      final controller = _controller(folder);
      await controller.retain(_locator);

      await expectLater(
        controller.convertCollaborationForm(
          scope: _scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<StateError>()),
      );

      // The failure is recoverable rather than a folder nobody can annotate
      // until they restart — and it re-discovers the untouched source, so the
      // form on screen is what is actually on disk.
      expect(controller.storeFor(_locator), isNotNull);
      expect(controller.collaborationFormOf(_scope),
          WebworkCollaborationForm.yaml);
      expect(folder.built, hasLength(2), reason: 'torn down, then rebuilt');
      controller.dispose();
    });

    test('WONEPRPC14-15: a flush that fails aborts before anything is torn '
        'down [0918]', () async {
      final folder = _Folder();
      final controller = _controller(folder);
      await controller.retain(_locator);
      final store = folder.built.single
        ..flushError = StateError('the sidecar is read-only');

      await expectLater(
        controller.convertCollaborationForm(
          scope: _scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<StateError>()),
      );
      expect(store.disposals, 0);
      expect(folder.requested, isEmpty);
      expect(controller.storeFor(_locator), same(store));
      controller.dispose();
    });

    test('WONEPRPC14-16: a build with no converter says so, and refuses '
        '[0918]', () async {
      final folder = _Folder();
      final controller = _controller(folder, withConverter: false);
      await controller.retain(_locator);

      expect(controller.canConvertCollaborationForm, isFalse);
      await expectLater(
        controller.convertCollaborationForm(
          scope: _scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<StateError>()),
      );
      controller.dispose();
    });

    test('WONEPRPC14-17: a backend with no collaboration file has no form to '
        'convert [0918]', () async {
      final folder = _Folder();
      final controller = _controller(folder);
      const document = 'github:acme/docs/handbook.webwork.kdbx';
      await controller.retain(document);
      final scope = WebworkAnnotationScope.forDocument(document);

      expect(controller.collaborationFormOf(scope), isNull);
      await expectLater(
        controller.convertCollaborationForm(
          scope: scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<StateError>()),
      );
      controller.dispose();
    });

    test('WONEPRPC14-18: converting to the form it already has is refused '
        '[0918]', () async {
      final folder = _Folder(form: WebworkCollaborationForm.kdbx);
      final controller = _controller(folder);
      await controller.retain(_locator);

      await expectLater(
        controller.convertCollaborationForm(
          scope: _scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(folder.requested, isEmpty);
      controller.dispose();
    });

    test('WONEPRPC14-19: a closed folder has nothing to convert [0918]',
        () async {
      final controller = _controller(_Folder());
      await expectLater(
        controller.convertCollaborationForm(
          scope: _scope,
          target: WebworkCollaborationForm.kdbx,
        ),
        throwsA(isA<StateError>()),
      );
      controller.dispose();
    });
  });
}
