/// 07_woneb18 — *Open in another app* on a phone or tablet (OR-12): the
/// hand-over folder, the watch for a changed copy, the file actions over it
/// and the channel's refusal.
///
/// - HO-1: a hand-over writes the exact bytes into a folder of its own and
///   opens that copy with its type and the app's title;
/// - HO-2: a copy that changed is passed on when the app comes back to the
///   foreground, once per change; an unchanged one is not;
/// - HO-3: a hand-over no app takes is undone and the error passed on;
/// - HO-4: dispose and clear remove the copies;
/// - HO-5: the file actions run the round trip: out through the hand-over,
///   back through the document picker with the file's extension;
/// - HO-6: the browser's *Open externally* hands over without watching;
/// - HO-7: the channel's `noApp` becomes the app's sentence.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_kdbx_store/tom_kdbx_store.dart';
import 'package:tom_webwork_desktop/tom_webwork_desktop.dart';
import 'package:tom_webwork_mobile/src/another_app.dart';
import 'package:tom_webwork_mobile/src/sandbox_files.dart';
import 'package:tom_webwork_ui/tom_webwork_ui.dart';

Directory _scratch() {
  var dir = Directory.current;
  while (!Directory('${dir.path}/ztmp').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('no ztmp above ${Directory.current.path}');
    }
    dir = parent;
  }
  final root = (Directory(
    '${dir.path}/ztmp/webwork_07_woneb18_handover',
  )..createSync(recursive: true)).createTempSync('h-');
  addTearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });
  return root;
}

final _docx = WebworkAttachmentFile(
  name: 'letter.docx',
  mimeType:
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  bytes: Uint8List.fromList([80, 75, 1, 2, 3]),
);

/// The native hand-over, recorded.
class _Opened {
  final calls = <({String path, String mimeType, String title})>[];
  Object? error;

  Future<void> call(String path, String mimeType, String title) async {
    calls.add((path: path, mimeType: mimeType, title: title));
    if (error case final error?) throw error;
  }
}

/// Host files whose document picker answers [picked].
class _Pickers implements WebworkHostFiles {
  WebworkAttachmentFile? picked;
  final asked = <({String label, List<String> extensions})>[];

  @override
  Future<WebworkAttachmentFile?> readFile({
    required String label,
    required List<String> extensions,
    List<String> mimeTypes = const [],
  }) async {
    asked.add((label: label, extensions: extensions));
    return picked;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

WebworkAppState _app() {
  final keys = WebworkKeyController(
    provider: TomKdbxKeyProvider(),
    store: TomInMemoryKeyStore(),
  );
  return WebworkAppState(
    workspace: WebworkWorkspaceController(),
    lifecycle: WebworkLifecycleController(
      keys: keys,
      backends: const [TomLocalFileSystemStorage()],
    ),
    keys: keys,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HO-1: a hand-over writes the bytes into a folder of its own and '
      'opens the copy [1228]', () async {
    final root = _scratch();
    final opened = _Opened();
    final handover = WebworkHandover(folder: root.path, open: opened.call);
    addTearDown(handover.dispose);
    final path = await handover.handOver(_docx);
    expect(File(path).readAsBytesSync(), _docx.bytes);
    expect(File(path).parent.parent.path, root.path);
    expect(opened.calls.single.path, path);
    expect(opened.calls.single.mimeType, _docx.mimeType);
    expect(opened.calls.single.title, 'Open letter.docx in');
    expect(handover.watched, isEmpty, reason: 'nothing to take back');

    final again = await handover.handOver(_docx);
    expect(again, isNot(path), reason: 'each hand-over has its own copy');
  });

  test('HO-2: a changed copy is passed on when the app is back, once per '
      'change [1228]', () async {
    final root = _scratch();
    final handover = WebworkHandover(folder: root.path, open: _Opened().call);
    addTearDown(handover.dispose);
    final returned = <Uint8List>[];
    final path = await handover.handOver(_docx, changed: returned.add);
    expect(handover.watched, [path]);

    await handover.checkReturned();
    expect(returned, isEmpty, reason: 'unchanged');

    File(path).writeAsBytesSync([80, 75, 9, 9]);
    handover.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await Future<void>.delayed(Duration.zero);
    expect(returned, isEmpty, reason: 'only coming back checks');
    handover.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(returned.single, [80, 75, 9, 9]);

    await handover.checkReturned();
    expect(returned, hasLength(1), reason: 'the same change once');
    File(path).writeAsBytesSync([80, 75, 7]);
    await handover.checkReturned();
    expect(returned.last, [80, 75, 7]);
  });

  test('HO-3: a hand-over no app takes is undone [1228]', () async {
    final root = _scratch();
    final opened = _Opened()..error = StateError('no app');
    final handover = WebworkHandover(folder: root.path, open: opened.call);
    addTearDown(handover.dispose);
    await expectLater(
      handover.handOver(_docx, changed: (_) {}),
      throwsA(isA<StateError>()),
    );
    expect(handover.watched, isEmpty);
    expect(root.listSync(), isEmpty, reason: 'the copy is removed');
  });

  test('HO-4: dispose and clear remove the copies [1228]', () async {
    final root = _scratch();
    final folder = '${root.path}/handover';
    final handover = WebworkHandover(folder: folder, open: _Opened().call);
    await handover.handOver(_docx, changed: (_) {});
    await handover.dispose();
    expect(Directory(folder).existsSync(), isFalse);
    expect(handover.watched, isEmpty);

    File('$folder/old/a.docx').createSync(recursive: true);
    await WebworkHandover.clear(folder);
    expect(Directory(folder).existsSync(), isFalse);
    await WebworkHandover.clear(folder);
  });

  test('HO-5: the file actions run the round trip [1228]', () async {
    final root = _scratch();
    final opened = _Opened();
    final handover = WebworkHandover(folder: root.path, open: opened.call);
    addTearDown(handover.dispose);
    final pickers = _Pickers();
    final app = _app();
    addTearDown(app.dispose);
    final actions = WebworkMobileFileActions(
      app,
      pickers: pickers,
      handover: handover,
      newDocumentTitle: () => 'New',
      saveAsTitle: () => 'Save as',
    );
    final returned = <Uint8List>[];
    await actions.openInAnotherApp(_docx, changed: returned.add);
    expect(opened.calls, hasLength(1));
    File(opened.calls.single.path).writeAsBytesSync([1]);
    await handover.checkReturned();
    expect(returned.single, [1]);

    expect(await actions.takeBackChangedCopy(_docx), isNull, reason: 'cancel');
    pickers.picked = WebworkAttachmentFile(
      name: 'letter (edited).docx',
      mimeType: _docx.mimeType,
      bytes: Uint8List.fromList([2]),
    );
    expect(await actions.takeBackChangedCopy(_docx), [2]);
    expect(pickers.asked.last.extensions, ['docx']);
    expect(pickers.asked.last.label, 'The changed copy of letter.docx');
  });

  test('HO-6: the browser\'s Open externally hands over without watching '
      '[1228]', () async {
    final root = _scratch();
    final opened = _Opened();
    final handover = WebworkHandover(folder: root.path, open: opened.call);
    addTearDown(handover.dispose);
    final files = WebworkSandboxFiles(
      root: root.path,
      context: () => null,
      handover: handover,
    );
    await files.openExternally(_docx);
    expect(opened.calls, hasLength(1));
    expect(handover.watched, isEmpty);
  });

  test('HO-7: no app on the device: the app\'s sentence [1228]', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(webworkAnotherAppChannel, (call) async {
      calls.add(call);
      throw PlatformException(code: 'noApp');
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(webworkAnotherAppChannel, null),
    );
    await expectLater(
      webworkOpenFileInAnotherApp('/h/x/letter.docx', 'a/b', 'Open'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          startsWith('No app on this device opens letter.docx'),
        ),
      ),
    );
    expect(calls.single.method, 'openFile');
    expect(calls.single.arguments, {
      'path': '/h/x/letter.docx',
      'mimeType': 'a/b',
      'title': 'Open',
    });
    await expectLater(
      webworkMobileOpenUri(Uri.parse('https://example.org/a')),
      throwsA(isA<StateError>()),
    );
    expect(calls.last.method, 'openUri');
  });
}
